#ifndef EASYBOT_CORE_H
#define EASYBOT_CORE_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct EbRig EbRig;
typedef struct EbEngine EbEngine;

/* Bone IDs */
#define EB_BONE_PELVIS    0
#define EB_BONE_LEG_BACK  1
#define EB_BONE_LEG_FRONT 2
#define EB_BONE_TORSO     3
#define EB_BONE_ARM_BACK  4
#define EB_BONE_HEAD      5
#define EB_BONE_EYES      6
#define EB_BONE_ARM_FRONT 7
#define EB_BONE_MASK 8
#define EB_BONE_BAND 9
#define EB_BONE_CUP 10
#define EB_BONE_SQUARE_HOLD 11
#define EB_BONE_COUNT 12

/* Bot States */
#define EB_STATE_IDLE  0
#define EB_STATE_WALK  1
#define EB_STATE_TURN  2
#define EB_STATE_AIM   3
#define EB_STATE_SHOOT 4
#define EB_STATE_DRAG  5
#define EB_STATE_FALL  6

/* Path Command Kinds */
#define EB_CMD_MOVE  0
#define EB_CMD_LINE  1
#define EB_CMD_QUAD  2
#define EB_CMD_CUBIC 3
#define EB_CMD_CLOSE 4

/* Gradient Kinds */
#define EB_GRAD_LINEAR 0
#define EB_GRAD_RADIAL 1

typedef struct {
    uint8_t kind;
    float x1, y1;
    float x2, y2;
    float x3, y3;
} EbPathCmd;

typedef struct {
    float offset;
    float r, g, b, a;
} EbGradStop;

typedef struct {
    uint8_t kind;       /* 0=linear, 1=radial */
    bool user_space;    /* false=objectBoundingBox, true=userSpaceOnUse */
    float x1, y1;       /* linear: x1,y1; radial: cx,cy */
    float x2, y2;       /* linear: x2,y2; radial: fx,fy */
    float r;            /* radial: r */
} EbGradientInfo;

typedef struct {
    uint8_t bone_id;
    bool has_fill;
    int32_t fill_grad_idx; /* -1 = solid fill, >=0 = gradient index */
    float fill_r, fill_g, fill_b, fill_a;
    bool has_stroke;
    float stroke_r, stroke_g, stroke_b, stroke_a;
    float stroke_width;
    uint8_t line_cap;   /* 0=butt, 1=round, 2=square */
    uint8_t line_join;  /* 0=miter, 1=round, 2=bevel */
} EbShapeInfo;

typedef struct {
    float tx;
    float ty;
    float rot; /* radians */
    float sx;
    float sy;
} EbBonePose;

typedef struct {
    bool patrol_enabled;
    uint32_t fps;
    float scale;
    bool shoot_bursts_enabled;
    bool avoid_typing_bar;
} EbConfig;

typedef struct {
    uint8_t state;
    float x;
    float y;
    float yaw;
    bool needs_redraw;
    bool pos_changed;
    uint32_t next_wake_ms;
    bool shot_fired;
    float muzzle_x;
    float muzzle_y;
    float aim_angle;
    EbBonePose bones[EB_BONE_COUNT];
} EbFrameOut;

/* SVG Rig API */
EbRig* eb_rig_load_svg(const uint8_t* bytes, size_t len);
void eb_rig_free(EbRig* rig);
void eb_rig_viewbox(const EbRig* rig, float* x, float* y, float* w, float* h);
bool eb_rig_bone_pivot(const EbRig* rig, uint8_t bone_id, float* px, float* py);
uint32_t eb_rig_shape_count(const EbRig* rig);
bool eb_rig_shape_info(const EbRig* rig, uint32_t idx, EbShapeInfo* out);
bool eb_rig_shape_cmds(const EbRig* rig, uint32_t idx, const EbPathCmd** out_ptr, uint32_t* out_len);
uint32_t eb_rig_gradient_count(const EbRig* rig);
bool eb_rig_gradient_info(const EbRig* rig, uint32_t idx, EbGradientInfo* out);
bool eb_rig_gradient_stops(const EbRig* rig, uint32_t idx, const EbGradStop** out_ptr, uint32_t* out_len);

/* State Engine API */
EbEngine* eb_engine_new(float screen_w, float screen_h, float start_x, float start_y);
void eb_engine_free(EbEngine* eng);
void eb_engine_set_config(EbEngine* eng, const EbConfig* cfg);
void eb_engine_set_screen(EbEngine* eng, float min_x, float min_y, float width, float height, float ground_y);
void eb_engine_dodge(EbEngine* eng, float target, uint64_t now_ms);
void eb_engine_notify_mouse(EbEngine* eng, float mx, float my, bool hold_aim, uint64_t now_ms);
void eb_engine_drag_start(EbEngine* eng, float mx, float my, uint64_t now_ms);
void eb_engine_drag_move(EbEngine* eng, float x, float y, uint64_t now_ms);
void eb_engine_drag_end(EbEngine* eng, uint64_t now_ms);
void eb_engine_trigger_shoot(EbEngine* eng, float target_x, float target_y, uint64_t now_ms);
void eb_engine_tick(EbEngine* eng, uint64_t now_ms, EbFrameOut* out);

#ifdef __cplusplus
}
#endif

#endif /* EASYBOT_CORE_H */
