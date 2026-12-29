use std::slice;
use crate::svg::*;
use crate::engine::*;

#[no_mangle]
pub unsafe extern "C" fn eb_rig_load_svg(bytes: *const u8, len: usize) -> *mut EbRig {
    if bytes.is_null() || len == 0 {
        return std::ptr::null_mut();
    }
    let slice = slice::from_raw_parts(bytes, len);
    let Ok(text) = std::str::from_utf8(slice) else {
        return std::ptr::null_mut();
    };
    match EbRig::parse_svg(text) {
        Ok(rig) => Box::into_raw(Box::new(rig)),
        Err(_) => std::ptr::null_mut(),
    }
}

#[no_mangle]
pub unsafe extern "C" fn eb_rig_free(rig: *mut EbRig) {
    if !rig.is_null() {
        drop(Box::from_raw(rig));
    }
}

#[no_mangle]
pub unsafe extern "C" fn eb_rig_viewbox(rig: *const EbRig, x: *mut f32, y: *mut f32, w: *mut f32, h: *mut f32) {
    if rig.is_null() { return; }
    let r = &*rig;
    if !x.is_null() { *x = r.vb_x; }
    if !y.is_null() { *y = r.vb_y; }
    if !w.is_null() { *w = r.vb_w; }
    if !h.is_null() { *h = r.vb_h; }
}

#[no_mangle]
pub unsafe extern "C" fn eb_rig_bone_pivot(rig: *const EbRig, bone_id: u8, px: *mut f32, py: *mut f32) -> bool {
    if rig.is_null() || (bone_id as usize) >= BONE_COUNT {
        return false;
    }
    let r = &*rig;
    let (x, y) = r.pivots[bone_id as usize];
    if !px.is_null() { *px = x; }
    if !py.is_null() { *py = y; }
    true
}

#[no_mangle]
pub unsafe extern "C" fn eb_rig_shape_count(rig: *const EbRig) -> u32 {
    if rig.is_null() { return 0; }
    (*rig).shapes.len() as u32
}

#[no_mangle]
pub unsafe extern "C" fn eb_rig_shape_info(rig: *const EbRig, idx: u32, out: *mut EbShapeInfo) -> bool {
    if rig.is_null() || out.is_null() { return false; }
    let r = &*rig;
    let Some(s) = r.shapes.get(idx as usize) else { return false; };
    *out = s.info;
    true
}

#[no_mangle]
pub unsafe extern "C" fn eb_rig_shape_cmds(rig: *const EbRig, idx: u32, out_ptr: *mut *const EbPathCmd, out_len: *mut u32) -> bool {
    if rig.is_null() || out_ptr.is_null() || out_len.is_null() { return false; }
    let r = &*rig;
    let Some(s) = r.shapes.get(idx as usize) else { return false; };
    *out_ptr = s.cmds.as_ptr();
    *out_len = s.cmds.len() as u32;
    true
}

#[no_mangle]
pub extern "C" fn eb_engine_new(screen_w: f32, screen_h: f32, start_x: f32, start_y: f32) -> *mut EbEngine {
    Box::into_raw(Box::new(EbEngine::new(screen_w, screen_h, start_x, start_y)))
}

#[no_mangle]
pub unsafe extern "C" fn eb_engine_free(eng: *mut EbEngine) {
    if !eng.is_null() {
        drop(Box::from_raw(eng));
    }
}

#[no_mangle]
pub unsafe extern "C" fn eb_engine_set_config(eng: *mut EbEngine, cfg: *const EbConfig) {
    if eng.is_null() || cfg.is_null() { return; }
    (*eng).set_config(*cfg);
}

#[no_mangle]
pub unsafe extern "C" fn eb_engine_set_screen(eng: *mut EbEngine, min_x: f32, min_y: f32, width: f32, height: f32, ground_y: f32) {
    if eng.is_null() { return; }
    (*eng).set_screen(min_x, min_y, width, height, ground_y);
}

#[no_mangle]
pub unsafe extern "C" fn eb_engine_notify_mouse(eng: *mut EbEngine, mx: f32, my: f32, hold_aim: bool, now_ms: u64) {
    if eng.is_null() { return; }
    (*eng).notify_mouse(mx, my, hold_aim, now_ms);
}

#[no_mangle]
pub unsafe extern "C" fn eb_engine_drag_start(eng: *mut EbEngine, mx: f32, my: f32, now_ms: u64) {
    if eng.is_null() { return; }
    (*eng).drag_start(mx, my, now_ms);
}

#[no_mangle]
pub unsafe extern "C" fn eb_engine_drag_move(eng: *mut EbEngine, x: f32, y: f32, now_ms: u64) {
    if eng.is_null() { return; }
    (*eng).drag_move(x, y, now_ms);
}

#[no_mangle]
pub unsafe extern "C" fn eb_engine_drag_end(eng: *mut EbEngine, now_ms: u64) {
    if eng.is_null() { return; }
    (*eng).drag_end(now_ms);
}

#[no_mangle]
pub unsafe extern "C" fn eb_engine_trigger_shoot(eng: *mut EbEngine, target_x: f32, target_y: f32, now_ms: u64) {
    if eng.is_null() { return; }
    (*eng).trigger_shoot(target_x, target_y, now_ms);
}

#[no_mangle]
pub unsafe extern "C" fn eb_engine_tick(eng: *mut EbEngine, now_ms: u64, out: *mut EbFrameOut) {
    if eng.is_null() || out.is_null() { return; }
    (*eng).tick(now_ms, &mut *out);
}

#[no_mangle]
pub unsafe extern "C" fn eb_rig_gradient_count(rig: *const EbRig) -> u32 {
    if rig.is_null() { return 0; }
    (*rig).gradients.len() as u32
}

#[no_mangle]
pub unsafe extern "C" fn eb_rig_gradient_info(rig: *const EbRig, idx: u32, out: *mut EbGradientInfo) -> bool {
    if rig.is_null() || out.is_null() { return false; }
    let r = &*rig;
    let Some(g) = r.gradients.get(idx as usize) else { return false; };
    *out = g.info;
    true
}

#[no_mangle]
pub unsafe extern "C" fn eb_rig_gradient_stops(rig: *const EbRig, idx: u32, out_ptr: *mut *const EbGradStop, out_len: *mut u32) -> bool {
    if rig.is_null() || out_ptr.is_null() || out_len.is_null() { return false; }
    let r = &*rig;
    let Some(g) = r.gradients.get(idx as usize) else { return false; };
    *out_ptr = g.stops.as_ptr();
    *out_len = g.stops.len() as u32;
    true
}

#[no_mangle]
pub unsafe extern "C" fn eb_engine_dodge(eng: *mut EbEngine, target: f32, now_ms: u64) {
    if let Some(engine) = eng.as_mut() { engine.dodge(target, now_ms); }
}
