use crate::svg::*;

pub const STATE_IDLE: u8 = 0;
pub const STATE_WALK: u8 = 1;
pub const STATE_TURN: u8 = 2;
pub const STATE_AIM: u8 = 3;
pub const STATE_SHOOT: u8 = 4;
pub const STATE_DRAG: u8 = 5;
pub const STATE_FALL: u8 = 6;

#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct EbBonePose {
    pub tx: f32,
    pub ty: f32,
    pub rot: f32,
    pub sx: f32,
    pub sy: f32,
}

impl Default for EbBonePose {
    fn default() -> Self {
        Self { tx: 0.0, ty: 0.0, rot: 0.0, sx: 1.0, sy: 1.0 }
    }
}

#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct EbConfig {
    pub patrol_enabled: bool,
    pub fps: u32,
    pub scale: f32,
    pub shoot_bursts_enabled: bool,
    pub avoid_typing_bar: bool,
}

impl Default for EbConfig {
    fn default() -> Self {
        Self {
            patrol_enabled: true,
            fps: 30,
            scale: 1.0,
            shoot_bursts_enabled: true,
            avoid_typing_bar: true,
        }
    }
}

#[repr(C)]
#[derive(Clone, Copy, Debug, Default)]
pub struct EbFrameOut {
    pub state: u8,
    pub x: f32,
    pub y: f32,
    pub yaw: f32,
    pub needs_redraw: bool,
    pub pos_changed: bool,
    pub next_wake_ms: u32,
    pub shot_fired: bool,
    pub muzzle_x: f32,
    pub muzzle_y: f32,
    pub aim_angle: f32,
    pub bones: [EbBonePose; BONE_COUNT],
}

pub struct EbEngine {
    cfg: EbConfig,
    screen_min_x: f32,
    screen_min_y: f32,
    screen_w: f32,
    screen_h: f32,
    ground_y: f32,

    state: u8,
    x: f32,
    y: f32,
    last_out_x: f32,
    last_out_y: f32,
    vy: f32,

    facing: f32,         // +1.0 right, -1.0 left
    yaw: f32, // smoothly interpolated during 0.28s grounded Turn
    turn_from: f32,
    turn_to: f32,
    turn_start_ms: u64,
    after_turn_state: u8,

    target_x: f32,
    walk_phase: f32,
    walk_blend: f32,

    mouse_x: f32,
    mouse_y: f32,
    dodging: bool,
    dodge_start_ms: u64,
    tracking_mouse: bool,

    // Smoothly damped aim, head, torso & eye tracking
    aim_angle_curr: f32,
    head_rot_curr: f32,
    torso_rot_curr: f32,
    eye_tx_curr: f32,
    eye_ty_curr: f32,
    last_turn_ms: u64,

    drag_vx: f32,
    last_drag_x: f32,
    last_drag_ms: u64,

    shoot_start_ms: u64,
    shoot_target_x: f32,
    shoot_target_y: f32,
    shoot_emitted: bool,

    land_start_ms: u64,
    landing_active: bool,
    land_impact: f32,

    blink_active: bool,
    blink_end_ms: u64,
    next_blink_ms: u64,
    next_patrol_ms: u64,

    last_tick_ms: u64,
    idle_settled: bool,
    rng_state: u64,
}

impl EbEngine {
    pub fn new(screen_w: f32, screen_h: f32, start_x: f32, start_y: f32) -> Self {
        Self {
            cfg: EbConfig::default(),
            screen_min_x: 0.0,
            screen_min_y: 0.0,
            screen_w: screen_w.max(320.0),
            screen_h: screen_h.max(240.0),
            ground_y: start_y,
            state: STATE_IDLE,
            x: start_x,
            y: start_y,
            last_out_x: f32::NAN,
            last_out_y: f32::NAN,
            vy: 0.0,
            facing: 1.0,
            yaw: 1.0,
            turn_from: 1.0,
            turn_to: 1.0,
            turn_start_ms: 0,
            after_turn_state: STATE_IDLE,
            target_x: start_x,
            walk_phase: 0.0,
            walk_blend: 0.0,
            mouse_x: start_x,
            mouse_y: start_y,
            dodging: false,
            dodge_start_ms: 0,
            tracking_mouse: false,
            aim_angle_curr: 0.0,
            head_rot_curr: 0.0,
            torso_rot_curr: 0.0,
            eye_tx_curr: 0.0,
            eye_ty_curr: 0.0,
            last_turn_ms: 0,
            drag_vx: 0.0,
            last_drag_x: start_x,
            last_drag_ms: 0,
            shoot_start_ms: 0,
            shoot_target_x: start_x + 120.0,
            shoot_target_y: start_y + 80.0,
            shoot_emitted: false,
            land_start_ms: 0,
            landing_active: false,
            land_impact: 1.0,
            blink_active: false,
            blink_end_ms: 0,
            next_blink_ms: 5200,
            next_patrol_ms: 4500,
            last_tick_ms: 0,
            idle_settled: false,
            rng_state: 0x5EED_CAFE_1234_5678,
        }
    }

    fn next_rand(&mut self) -> f32 {
        let mut x = self.rng_state;
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        self.rng_state = x;
        ((x >> 40) as f32) / ((1u64 << 24) as f32)
    }

    fn bot_width(&self) -> f32 {
        160.0 * self.cfg.scale.clamp(0.4, 2.0)
    }

    fn bot_height(&self) -> f32 {
        192.0 * self.cfg.scale.clamp(0.4, 2.0)
    }

    fn active_frame_ms(&self) -> u32 {
        if self.cfg.fps >= 50 { 16 } else { 33 }
    }

    pub fn set_config(&mut self, cfg: EbConfig) {
        let patrol_turned_on = !self.cfg.patrol_enabled && cfg.patrol_enabled;
        self.cfg = cfg;
        self.cfg.scale = self.cfg.scale.clamp(0.4, 2.0);
        self.idle_settled = false;
        if patrol_turned_on && self.state == STATE_IDLE {
            self.next_patrol_ms = self.last_tick_ms.saturating_add(600);
        }
    }

    pub fn set_screen(&mut self, min_x: f32, min_y: f32, width: f32, height: f32, ground_y: f32) {
        self.screen_min_x = min_x;
        self.screen_min_y = min_y;
        self.screen_w = width.max(320.0);
        self.screen_h = height.max(240.0);
        self.ground_y = ground_y;
        let max_x = (self.screen_min_x + self.screen_w - self.bot_width()).max(self.screen_min_x);
        self.x = self.x.clamp(self.screen_min_x, max_x);
        if self.state != STATE_DRAG && self.state != STATE_FALL {
            self.y = self.ground_y;
        }
        self.idle_settled = false;
    }

    pub fn notify_mouse(&mut self, mx: f32, my: f32, hold_aim: bool, now_ms: u64) {
        self.mouse_x = mx;
        self.mouse_y = my;
        let distance = (mx - self.x - self.bot_width()/2.0).hypot(my - self.y - self.bot_height()/2.0);
        let near = hold_aim || distance <= 420.0;
        if self.tracking_mouse && !near {
            self.next_patrol_ms = now_ms + 1800;
        }
        self.tracking_mouse = near;
        if hold_aim { self.dodging = false; }
        if self.dodging || self.landing_active || matches!(self.state, STATE_DRAG | STATE_FALL) {
            return;
        }
        if near {
            self.walk_blend = 0.0;
            self.idle_settled = false;
            if self.state == STATE_TURN {
                self.after_turn_state = STATE_AIM;
            } else if self.state != STATE_SHOOT || hold_aim {
                self.state = STATE_AIM;
            }
        }
    }

    pub fn dodge(&mut self, target: f32, now_ms: u64) {
        if self.dodging || self.landing_active || matches!(self.state, STATE_DRAG | STATE_FALL | STATE_SHOOT) { return; }
        let right = self.screen_min_x + (self.screen_w - self.bot_width()).max(0.0);
        self.target_x = target.clamp(self.screen_min_x, right);
        if (self.target_x - self.x).abs() < 2.0 { return; }
        self.dodging = true;
        self.dodge_start_ms = now_ms;
        self.walk_blend = 0.0;
        self.idle_settled = false;
        let facing = (self.target_x - self.x).signum();
        if self.yaw != facing {
            self.start_turn(facing, STATE_WALK, now_ms);
        } else {
            self.state = STATE_WALK;
        }
    }

    pub fn drag_start(&mut self, x: f32, y: f32, now_ms: u64) {
        self.yaw = self.facing;
        self.state = STATE_DRAG;
        self.dodging = false;
        self.tracking_mouse = false;
        self.aim_angle_curr = 0.0;
        self.head_rot_curr = 0.0;
        self.torso_rot_curr = 0.0;
        self.eye_tx_curr = 0.0;
        self.eye_ty_curr = 0.0;
        self.x = x;
        self.y = y;
        self.last_drag_x = x;
        self.last_drag_ms = now_ms;
        self.drag_vx = 0.0;
        self.vy = 0.0;
        self.landing_active = false;
        self.walk_blend = 0.0;
        self.idle_settled = false;
    }

    pub fn drag_move(&mut self, x: f32, y: f32, now_ms: u64) {
        let dt = ((now_ms.saturating_sub(self.last_drag_ms)) as f32 / 1000.0).max(0.008);
        let vx = (x - self.last_drag_x) / dt;
        self.drag_vx = self.drag_vx * 0.65 + vx * 0.35;
        self.x = x;
        self.y = y;
        self.last_drag_x = x;
        self.last_drag_ms = now_ms;
        self.state = STATE_DRAG;
        self.idle_settled = false;
    }

    pub fn drag_end(&mut self, now_ms: u64) {
        self.last_tick_ms = now_ms;
        self.next_patrol_ms = now_ms + 3500;
        if self.y > self.ground_y {
            self.state = STATE_FALL;
            self.vy = 0.0;
        } else {
            self.y = self.ground_y;
            self.state = STATE_IDLE;
            self.landing_active = true;
            self.land_impact = 0.78;
            self.land_start_ms = now_ms;
        }
        self.idle_settled = false;
    }

    pub fn trigger_shoot(&mut self, target_x: f32, target_y: f32, now_ms: u64) {
        if !self.cfg.shoot_bursts_enabled || self.landing_active || matches!(self.state, STATE_DRAG | STATE_FALL) {
            return;
        }
        let cx = self.x + self.bot_width() * 0.5;
        let dx = target_x - cx;
        let want_facing = if dx.abs() > 45.0 {
            if dx >= 0.0 { 1.0 } else { -1.0 }
        } else {
            self.facing
        };
        self.dodging = false;
        self.shoot_target_x = target_x;
        self.shoot_target_y = target_y;
        self.shoot_start_ms = now_ms;
        self.shoot_emitted = false;
        self.idle_settled = false;

        if (want_facing - self.facing).abs() > 0.5 {
            self.start_turn(want_facing, STATE_SHOOT, now_ms);
        } else if self.state == STATE_TURN {
            self.after_turn_state = STATE_SHOOT;
        } else {
            self.state = STATE_SHOOT;
        }
    }

    fn start_turn(&mut self, to_facing: f32, next_state: u8, now_ms: u64) {
        self.turn_from = self.yaw;
        self.turn_to = to_facing;
        self.facing = to_facing;
        self.turn_start_ms = now_ms;
        self.last_turn_ms = now_ms;
        self.after_turn_state = next_state;
        self.state = STATE_TURN;
        self.idle_settled = false;
    }

    fn pick_patrol_target(&mut self) -> f32 {
        let min_x = self.screen_min_x + 24.0;
        let max_x = (self.screen_min_x + self.screen_w - self.bot_width() - 24.0).max(min_x + 10.0);
        let span = max_x - min_x;
        for _ in 0..8 {
            let r = self.next_rand();
            let candidate = min_x + r * span;
            if (candidate - self.x).abs() < 120.0 {
                continue;
            }
            if self.cfg.avoid_typing_bar {
                let norm = (candidate - min_x) / span.max(1.0);
                if norm > 0.28 && norm < 0.72 {
                    continue;
                }
            }
            return candidate;
        }
        if self.x > min_x + span * 0.5 { min_x + 40.0 } else { max_x - 40.0 }
    }

    pub fn tick(&mut self, now_ms: u64, out: &mut EbFrameOut) {
        if self.last_tick_ms == 0 {
            self.last_tick_ms = now_ms;
            self.next_blink_ms = now_ms.saturating_add(4500);
            self.next_patrol_ms = now_ms.saturating_add(4000);
        }
        let dt_ms = now_ms.saturating_sub(self.last_tick_ms).min(100);
        let dt = dt_ms as f32 / 1000.0;
        self.last_tick_ms = now_ms;

        let mut bones = [EbBonePose::default(); BONE_COUNT];
        let mut needs_redraw = true;
        let mut next_wake_ms = self.active_frame_ms();
        let mut shot_fired = false;
        let mut muzzle_x = self.x + self.bot_width() * 0.5;
        let mut muzzle_y = self.y + self.bot_height() * 0.35;
        let mut aim_angle = self.aim_angle_curr;

        // Handle blink end
        if self.blink_active && now_ms >= self.blink_end_ms {
            self.blink_active = false;
            self.next_blink_ms = now_ms + 5500 + (self.next_rand() * 3500.0) as u64;
            self.idle_settled = false;
        }

        if self.state == STATE_IDLE && self.tracking_mouse && !self.landing_active {
            self.state = STATE_AIM;
        }
        match self.state {
            STATE_IDLE => {
                // Smoothly decay aim, head, torso & eye offsets back to 0 when returning to idle (unless landing)
                if !self.landing_active && (self.aim_angle_curr.abs() > 0.004
                    || self.head_rot_curr.abs() > 0.004
                    || self.torso_rot_curr.abs() > 0.003
                    || self.eye_tx_curr.abs() > 0.04
                    || self.eye_ty_curr.abs() > 0.04)
                {
                    let k = 1.0 - (-12.0 * dt).exp();
                    self.aim_angle_curr *= 1.0 - k;
                    self.head_rot_curr *= 1.0 - k;
                    self.torso_rot_curr *= 1.0 - k;
                    self.eye_tx_curr *= 1.0 - k;
                    self.eye_ty_curr *= 1.0 - k;
                    if self.aim_angle_curr.abs() < 0.004 { self.aim_angle_curr = 0.0; }
                    if self.head_rot_curr.abs() < 0.004 { self.head_rot_curr = 0.0; }
                    if self.torso_rot_curr.abs() < 0.003 { self.torso_rot_curr = 0.0; }
                    if self.eye_tx_curr.abs() < 0.04 { self.eye_tx_curr = 0.0; }
                    if self.eye_ty_curr.abs() < 0.04 { self.eye_ty_curr = 0.0; }
                    bones[BONE_ARM_FRONT as usize].rot = self.aim_angle_curr;
                    bones[BONE_HEAD as usize].rot = self.head_rot_curr;
                    bones[BONE_TORSO as usize].rot = self.torso_rot_curr;
                    bones[BONE_EYES as usize].tx = self.eye_tx_curr;
                    bones[BONE_EYES as usize].ty = self.eye_ty_curr;
                    self.idle_settled = false;
                    next_wake_ms = self.active_frame_ms();
                } else if self.landing_active {
                    // Weighty 360ms squash & crouch down + damped spring recovery!
                    let dur = 360.0_f32;
                    let t = (now_ms.saturating_sub(self.land_start_ms) as f32) / dur;
                    if t >= 1.0 {
                        self.landing_active = false;
                        self.idle_settled = false;
                    } else {
                        // Fast impact dip (with a brief hold), then damped spring recovery
                        let imp = self.land_impact.clamp(0.7, 1.25);
                        let squash = if t < 0.20 {
                            let u = t / 0.20;
                            (u * std::f32::consts::FRAC_PI_2).sin() * imp
                        } else {
                            let u = ((t - 0.39) / 0.61).max(0.0);
                            (-4.6 * u).exp() * (u * std::f32::consts::PI * 2.1).cos() * imp
                        };
                        let down = squash.max(-0.22);
                        bones[BONE_PELVIS as usize].sy = (1.0 - 0.36 * down).clamp(0.60, 1.06);
                        bones[BONE_PELVIS as usize].sx = (1.0 + 0.09 * down).clamp(0.95, 1.10);
                        // SVG pelvis y=192, boot sole y=235. Keep the sole fixed.
                        bones[BONE_PELVIS as usize].ty = 43.0 * (1.0 - bones[BONE_PELVIS as usize].sy);
                        bones[BONE_HEAD as usize].ty = 4.5 * down;
                        bones[BONE_HEAD as usize].rot = 0.06 * down.max(0.0);
                        bones[BONE_ARM_BACK as usize].rot = 0.22 * down.max(0.0);
                        bones[BONE_ARM_FRONT as usize].rot = -0.14 * down.max(0.0);
                        bones[BONE_EYES as usize].ty = 1.4 * down.max(0.0);
                        next_wake_ms = self.active_frame_ms();
                    }
                } else if self.cfg.patrol_enabled && now_ms >= self.next_patrol_ms {
                    let target = self.pick_patrol_target();
                    self.target_x = target;
                    self.walk_blend = 0.0;
                    let want_facing = if target >= self.x { 1.0 } else { -1.0 };
                    if (want_facing - self.facing).abs() > 0.5 {
                        self.start_turn(want_facing, STATE_WALK, now_ms);
                    } else {
                        self.state = STATE_WALK;
                    }
                    self.idle_settled = false;
                    next_wake_ms = self.active_frame_ms();
                } else if self.cfg.patrol_enabled && !self.blink_active && now_ms >= self.next_blink_ms {
                    self.blink_active = true;
                    self.blink_end_ms = now_ms + 115;
                    bones[BONE_EYES as usize].sy = 0.08;
                    next_wake_ms = 120;
                    self.idle_settled = false;
                } else if self.blink_active {
                    bones[BONE_EYES as usize].sy = 0.08;
                    next_wake_ms = self.blink_end_ms.saturating_sub(now_ms).max(16) as u32;
                } else {
                    // True 0 Hz idle sleep!
                    if self.idle_settled {
                        needs_redraw = false;
                    } else {
                        needs_redraw = true;
                        self.idle_settled = true;
                    }
                    next_wake_ms = if self.cfg.patrol_enabled {
                        self.next_patrol_ms.saturating_sub(now_ms).max(16) as u32
                    } else {
                        0 // no scheduled work until input
                    };
                }
            }

            STATE_TURN => {
                // Grounded 0.22s step-pivot turn with subtle crouch & foot shift
                let dur = 280.0_f32;
                let t = ((now_ms.saturating_sub(self.turn_start_ms) as f32) / dur).clamp(0.0, 1.0);
                let v = if t < 0.43 { t / 0.86 } else if t > 0.57 { (t - 0.14) / 0.86 } else { 0.5 };
                let u = v * v * (3.0 - 2.0 * v);
                self.yaw = self.turn_from + (self.turn_to - self.turn_from) * u;
                let phase = t * std::f32::consts::PI;
                let mid = phase.sin();
                let dip = mid * (1.5 + 2.5 * (2.0 * phase).sin());
                bones[BONE_PELVIS as usize].ty = dip;
                bones[BONE_PELVIS as usize].sy = 1.0 - dip / 43.0;
                bones[BONE_LEG_FRONT as usize].ty = -mid * 2.6;
                bones[BONE_LEG_BACK as usize].ty = mid * 1.8;
                if self.after_turn_state == STATE_AIM && self.tracking_mouse {
                    let yaw_blend = self.yaw.abs();
                    bones[BONE_ARM_FRONT as usize].rot = self.aim_angle_curr * yaw_blend;
                    bones[BONE_HEAD as usize].rot = self.head_rot_curr * yaw_blend;
                    bones[BONE_TORSO as usize].rot = self.torso_rot_curr * yaw_blend;
                    bones[BONE_EYES as usize].tx = self.eye_tx_curr * yaw_blend;
                    bones[BONE_EYES as usize].ty = self.eye_ty_curr;
                } else {
                    bones[BONE_HEAD as usize].rot = -mid * self.yaw.abs() * 0.06;
                }
                if t >= 1.0 {
                    self.yaw = self.turn_to;
                    self.state = self.after_turn_state;
                    if self.state == STATE_SHOOT {
                        self.shoot_start_ms = now_ms;
                    }
                }
            }

            STATE_WALK => {
                let dx = self.target_x - self.x;
                let dist = dx.abs();
                // Smooth acceleration at start & gentle deceleration near target
                let decel = (dist / 42.0).clamp(0.28, 1.0);
                self.walk_blend = (self.walk_blend + dt * 5.5).min(decel);
                let speed = 108.0 * self.cfg.scale.sqrt() * self.walk_blend;

                if dist <= speed * dt + 2.0 {
                    self.x = self.target_x;
                    self.walk_blend = 0.0;
                    self.state = STATE_IDLE;
                    self.idle_settled = false;
                    self.dodging = false;
                    self.next_patrol_ms = now_ms + 4500 + (self.next_rand() * 4000.0) as u64;
                } else {
                    let dir = if dx >= 0.0 { 1.0 } else { -1.0 };
                    self.x += dir * speed * dt;
                    self.walk_phase += dt * (8.2 + 2.0 * self.walk_blend);

                    let b = self.walk_blend;
                    let s = self.walk_phase.sin();
                    let c = self.walk_phase.cos();
                    let bob = s.abs();

                    // Weighty, cute chibi waddle-stride with foot lift & torso lean
                    bones[BONE_PELVIS as usize].ty = -bob * 4.2 * b;
                    bones[BONE_PELVIS as usize].rot = c * 0.03 * b;
                    bones[BONE_TORSO as usize].rot = (0.065 + c * 0.025) * b;
                    bones[BONE_HEAD as usize].rot = (-0.035 + s * 0.035) * b;
                    bones[BONE_HEAD as usize].ty = (1.0 - bob) * 1.4 * b;

                    // Asymmetric leg swing + subtle lift on forward swing
                    let front_swing = s * 0.44 * b;
                    let back_swing = -s * 0.40 * b;
                    bones[BONE_LEG_FRONT as usize].rot = front_swing;
                    bones[BONE_LEG_FRONT as usize].ty = -(-c).max(0.0) * 3.2 * b;
                    bones[BONE_LEG_BACK as usize].rot = back_swing;
                    bones[BONE_LEG_BACK as usize].ty = -(c).max(0.0) * 3.2 * b;

                    // Natural arm & rifle counter-swing
                    bones[BONE_ARM_BACK as usize].rot = s * 0.36 * b;
                    bones[BONE_ARM_FRONT as usize].rot = (-0.08 - s * 0.16) * b;
                    bones[BONE_EYES as usize].tx = 1.6 * b;
                }
            }

            STATE_AIM => {
                let cx = self.x + self.bot_width() * 0.5;
                let head_y = self.y + self.bot_height() * 0.62;
                let shoulder_y = self.y + self.bot_height() * 0.34;
                let dx = self.mouse_x - cx;
                let dy_head = self.mouse_y - head_y;
                let dy_shoulder = self.mouse_y - shoulder_y;
                if !self.tracking_mouse {
                    self.state = STATE_IDLE;
                    self.idle_settled = false;
                } else {
                    // Hysteresis deadzone + brief cooldown prevents midline jitter
                    if dx.abs() > 22.0 && now_ms.saturating_sub(self.last_turn_ms) >= 200 {
                        let want = if dx >= 0.0 { 1.0 } else { -1.0 };
                        if (want - self.facing).abs() > 0.5 {
                            self.start_turn(want, STATE_AIM, now_ms);
                        }
                    }
                    let scale = self.bot_width() / 200.0;
                    let signed_dx = dx * self.facing;
                    let aim_dx = (signed_dx + 21.0 * scale).max(24.0);
                    let target_angle = ((-dy_shoulder).atan2(aim_dx) - 9.0_f32.atan2(106.0)).clamp(-0.68, 0.52);
                    let target_head_rot = ((-dy_head).atan2(signed_dx.max(42.0))).clamp(-0.28, 0.24);
                    let target_torso_rot = (target_head_rot * 0.25).clamp(-0.08, 0.08);
                    let target_ex = (signed_dx / 85.0).clamp(-2.8, 3.8);
                    let target_ey = (-dy_head / 95.0).clamp(-2.2, 2.2);

                    // Frame-rate independent exponential smoothing for snappy, jitter-free tracking
                    let k = 1.0 - (-18.0 * dt).exp();
                    self.aim_angle_curr += (target_angle - self.aim_angle_curr) * k;
                    self.head_rot_curr += (target_head_rot - self.head_rot_curr) * k;
                    self.torso_rot_curr += (target_torso_rot - self.torso_rot_curr) * k;
                    self.eye_tx_curr += (target_ex - self.eye_tx_curr) * k;
                    self.eye_ty_curr += (target_ey - self.eye_ty_curr) * k;

                    if self.state == STATE_AIM
                        && (target_angle - self.aim_angle_curr).abs() < 0.002
                        && (target_head_rot - self.head_rot_curr).abs() < 0.002
                        && (target_torso_rot - self.torso_rot_curr).abs() < 0.002
                        && (target_ex - self.eye_tx_curr).abs() < 0.02
                        && (target_ey - self.eye_ty_curr).abs() < 0.02
                    {
                        next_wake_ms = 0;
                    }
                    aim_angle = self.aim_angle_curr;
                    bones[BONE_ARM_FRONT as usize].rot = self.aim_angle_curr;
                    bones[BONE_HEAD as usize].rot = self.head_rot_curr;
                    bones[BONE_TORSO as usize].rot = self.torso_rot_curr;
                    bones[BONE_EYES as usize].tx = self.eye_tx_curr;
                    bones[BONE_EYES as usize].ty = self.eye_ty_curr;
                }
            }

            STATE_SHOOT => {
                let elapsed = now_ms.saturating_sub(self.shoot_start_ms) as f32;
                let cx = self.x + self.bot_width() * 0.5;
                let cy = self.y + self.bot_height() * (78.0 / 240.0);
                let dx = self.shoot_target_x - cx;
                let dy = self.shoot_target_y - cy;
                let local_dx = (dx * self.facing + self.bot_width() * 0.105).max(12.0);
                let angle = ((-dy).atan2(local_dx) - 9.0_f32.atan2(106.0)).clamp(-0.7, 0.6);
                aim_angle = angle;
                self.aim_angle_curr = angle;

                if !self.shoot_emitted {
                    self.shoot_emitted = true;
                    shot_fired = true;
                    // SVG shoulder (79,162), muzzle (185,171), screen Y runs upward.
                    let scale = self.bot_width() / 200.0;
                    muzzle_x = cx + self.facing * scale * (-21.0 + 106.0 * angle.cos() - 9.0 * angle.sin());
                    muzzle_y = self.y + scale * (78.0 - 106.0 * angle.sin() - 9.0 * angle.cos());
                }

                let t = (elapsed / 260.0).clamp(0.0, 1.0);
                let recoil = (1.0 - t) * (t * std::f32::consts::PI * 2.0).sin().max(0.0);
                bones[BONE_ARM_FRONT as usize].rot = angle - recoil * 0.28;
                bones[BONE_ARM_FRONT as usize].tx = -recoil * 5.0;
                bones[BONE_TORSO as usize].rot = -recoil * 0.08;
                bones[BONE_HEAD as usize].rot = angle * 0.2 - recoil * 0.05;
                bones[BONE_EYES as usize].tx = 3.2;

                if t >= 1.0 {
                    self.state = STATE_IDLE;
                    self.idle_settled = false;
                }
            }

            STATE_DRAG => {
                self.drag_vx *= (-6.0 * dt).exp();
                if self.drag_vx.abs() < 1.0 {
                    self.drag_vx = 0.0;
                    next_wake_ms = 0;
                }
                let sway = (self.facing * self.drag_vx / 580.0).clamp(-0.55, 0.55);
                bones[BONE_PELVIS as usize].rot = sway * 0.34;
                bones[BONE_LEG_FRONT as usize].rot = sway * 0.85 + 0.26;
                bones[BONE_LEG_BACK as usize].rot = sway * 0.85 - 0.26;
                bones[BONE_ARM_BACK as usize].rot = -0.62 + sway * 0.28;
                bones[BONE_ARM_FRONT as usize].rot = -0.42 + sway * 0.28;
                bones[BONE_HEAD as usize].rot = -sway * 0.24;
                bones[BONE_EYES as usize].ty = -1.5;
            }

            STATE_FALL => {
                self.vy -= 2100.0 * dt; // macOS Y-up: falling decreases Y
                self.y += self.vy * dt;
                let fall_frac = ((-self.vy) / 1400.0).clamp(0.0, 1.0);
                bones[BONE_PELVIS as usize].sy = 1.0 + 0.06 * fall_frac;
                bones[BONE_PELVIS as usize].sx = 1.0 - 0.05 * fall_frac;
                bones[BONE_LEG_FRONT as usize].rot = 0.24 + 0.08 * fall_frac;
                bones[BONE_LEG_BACK as usize].rot = -0.24 - 0.08 * fall_frac;
                bones[BONE_ARM_BACK as usize].rot = -0.78;
                let flail = (self.vy / 110.0).sin();
                bones[BONE_ARM_FRONT as usize].rot = -0.58 + 0.17 * flail;
                bones[BONE_LEG_FRONT as usize].rot += 0.14 * flail;
                bones[BONE_LEG_BACK as usize].rot -= 0.14 * flail;
                bones[BONE_HEAD as usize].rot = -0.05 * fall_frac;
                bones[BONE_EYES as usize].ty = 1.8;

                if self.y <= self.ground_y {
                    let impact_v = (-self.vy / 850.0).clamp(0.82, 1.25);
                    self.y = self.ground_y;
                    self.vy = 0.0;
                    self.state = STATE_IDLE;
                    self.landing_active = true;
                    self.land_impact = impact_v;
                    self.land_start_ms = now_ms;
                    self.idle_settled = false;
                }
            }

            _ => {
                self.state = STATE_IDLE;
            }
        }

        if self.dodging {
            let progress = now_ms.saturating_sub(self.dodge_start_ms) as f32 / 250.0;
            if progress < 1.0 {
                bones[BONE_PELVIS as usize].ty -= 32.0 * progress * (1.0-progress);
            }
        }

        let pos_changed = self.last_out_x.is_nan()
            || (self.x - self.last_out_x).abs() > 0.05
            || (self.y - self.last_out_y).abs() > 0.05;
        if pos_changed {
            self.last_out_x = self.x;
            self.last_out_y = self.y;
        }

        out.state = self.state;
        out.x = self.x;
        out.y = self.y;
        out.yaw = self.yaw;
        out.needs_redraw = needs_redraw;
        out.pos_changed = pos_changed;
        out.next_wake_ms = next_wake_ms;
        out.shot_fired = shot_fired;
        out.muzzle_x = muzzle_x;
        out.muzzle_y = muzzle_y;
        out.aim_angle = aim_angle;
        out.bones = bones;
    }
}

#[cfg(test)]
mod motion_tests {
    use super::*;

    #[test]
    fn drag_falls_and_recovers_with_planted_feet() {
        for height in [1.0, 300.0] {
            let mut e = EbEngine::new(1440.0, 900.0, 400.0, 10.0);
            e.set_config(EbConfig { patrol_enabled: false, ..EbConfig::default() });
            let mut f = EbFrameOut::default();
            e.tick(100, &mut f);
            e.notify_mouse(580.0, 240.0, true, 200);
            e.tick(300, &mut f);
            e.drag_start(400.0, 10.0, 310);
            e.tick(310, &mut f);
            assert_eq!((f.x, f.y), (400.0, 10.0));
            e.drag_move(450.0, 10.0 + height, 350);
            e.tick(350, &mut f);
            assert_eq!(f.state, STATE_DRAG);
            assert!(f.bones[BONE_PELVIS as usize].rot.abs() > 0.05);
            e.drag_end(1000);
            e.tick(1000, &mut f);
            assert_eq!(f.state, STATE_FALL);
            assert!(f.bones[BONE_ARM_FRONT as usize].rot < -0.4);
            let mut t = 1000;
            while f.state == STATE_FALL {
                let previous = f.y;
                t += 33;
                e.tick(t, &mut f);
                assert!(f.y < previous && f.y >= 10.0);
            }
            assert_eq!(f.y, 10.0);
            e.tick(t+94, &mut f);
            let pelvis = f.bones[BONE_PELVIS as usize];
            assert!(pelvis.sy <= 0.75 && pelvis.sx > 1.05 && pelvis.ty > 10.0);
            assert!((pelvis.ty + 43.0*pelvis.sy - 43.0).abs() < 0.001);
            e.tick(t+220, &mut f);
            assert!(f.bones[BONE_PELVIS as usize].sy > 1.0);
            e.tick(t+370, &mut f);
            e.tick(t+403, &mut f);
            assert_eq!(f.bones[BONE_PELVIS as usize].sy, 1.0);
            assert_eq!(f.next_wake_ms, 0);
        }
    }

    #[test]
    fn dodge_respects_edges_and_interaction() {
        let mut e = EbEngine::new(900.0, 640.0, 600.0, 10.0);
        let mut f = EbFrameOut::default();
        e.tick(100, &mut f);
        e.dodge(950.0, 110);
        e.tick(210, &mut f);
        assert!(f.bones[BONE_PELVIS as usize].ty < -5.0);
        for t in (240..2600).step_by(33) { e.tick(t, &mut f); }
        assert_eq!(f.x, 740.0);
        e.dodge(200.0, 2700);
        e.notify_mouse(100.0, 300.0, true, 2750);
        for t in (2750..4100).step_by(33) { e.tick(t, &mut f); }
        assert_eq!((f.x, f.state, f.next_wake_ms), (740.0, STATE_AIM, 0));
        e.drag_start(700.0, 110.0, 4200);
        e.dodge(100.0, 4300);
        e.tick(4330, &mut f);
        assert_eq!((f.state, f.next_wake_ms), (STATE_DRAG, 0));
    }

    #[test]
    fn aim_interrupts_walk_sleeps_and_resumes_after_exit() {
        let mut e = EbEngine::new(1440.0, 900.0, 400.0, 10.0);
        let mut f = EbFrameOut::default();
        e.tick(100, &mut f);
        e.state = STATE_WALK;
        e.target_x = 900.0;
        e.tick(180, &mut f);
        let x = f.x;
        e.notify_mouse(x-50.0, 120.0, false, 200);
        e.tick(200, &mut f);
        assert_eq!(f.state, STATE_TURN);
        e.tick(480, &mut f);
        assert_eq!(f.yaw, -1.0);
        e.notify_mouse(-200.0, 520.0, true, 500);
        for t in (500..1500).step_by(33) { e.tick(t, &mut f); }
        assert_eq!(f.next_wake_ms, 0);
        e.tick(10000, &mut f);
        assert_eq!((f.state, f.x, f.next_wake_ms), (STATE_AIM, x, 0));
        e.notify_mouse(-200.0, 520.0, false, 10001);
        for t in (10001..11500).step_by(33) { e.tick(t, &mut f); }
        assert_eq!(f.state, STATE_IDLE);
        e.tick(11801, &mut f);
        assert!(matches!(f.state, STATE_WALK | STATE_TURN));
    }
}
