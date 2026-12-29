pub mod svg;
pub mod engine;
pub mod ffi;

#[cfg(test)]
mod tests {
    use super::svg::*;
    use super::engine::*;

    #[test]
    fn parses_flagship_ghost_svg() {
        let svg = include_str!("../../characters/ghost.svg");
        let rig = EbRig::parse_svg(svg).expect("should parse ghost.svg");
        assert_eq!((rig.vb_w, rig.vb_h), (200.0, 240.0));
        assert!(rig.shapes.len() >= 40, "expected >=40 shapes, got {}", rig.shapes.len());
        for b in 0..BONE_COUNT {
            assert!(rig.pivot_set[b], "bone {} missing data-pivot", b);
        }
    }

    #[test]
    fn idle_engine_sleeps_with_zero_redraws() {
        let mut eng = EbEngine::new(1440.0, 900.0, 1100.0, 80.0);
        let mut out = EbFrameOut {
            state: 0, x: 0.0, y: 0.0, yaw: 1.0,
            needs_redraw: false, pos_changed: false, next_wake_ms: 0,
            shot_fired: false, muzzle_x: 0.0, muzzle_y: 0.0, aim_angle: 0.0,
            bones: [EbBonePose::default(); BONE_COUNT],
        };
        eng.tick(1000, &mut out);
        assert_eq!(out.state, STATE_IDLE);
        assert!(out.needs_redraw);
        assert!(out.next_wake_ms >= 2500);

        eng.tick(3800, &mut out);
        assert_eq!(out.state, STATE_IDLE);
        assert!(!out.needs_redraw, "settled idle should not request redraw");
        assert!(!out.pos_changed, "settled idle should not report pos_changed");
    }

    #[test]
    fn turn_crosses_front_before_firing() {
        let mut eng = EbEngine::new(1440.0, 900.0, 1100.0, 80.0);
        let mut out = EbFrameOut::default();
        eng.trigger_shoot(800.0, 150.0, 1000);
        for (elapsed, expected) in [(0, 1.0), (132, 0.0), (150, 0.0), (280, -1.0)] {
            eng.tick(1000 + elapsed, &mut out);
            assert!((out.yaw - expected).abs() < 0.001);
            assert!(!out.shot_fired);
            assert!(out.needs_redraw);
        }
        eng.tick(1313, &mut out);
        assert!(out.shot_fired && out.muzzle_x < 1180.0);
    }

    #[test]
    fn dragging_interrupts_turn_and_disabled_patrol_sleeps() {
        let mut eng = EbEngine::new(1440.0, 900.0, 1100.0, 80.0);
        let mut out = EbFrameOut::default();
        eng.set_config(EbConfig { patrol_enabled: false, ..EbConfig::default() });
        eng.tick(1000, &mut out);
        assert_eq!(out.next_wake_ms, 0);
        eng.trigger_shoot(800.0, 150.0, 1100);
        eng.tick(1240, &mut out);
        eng.drag_start(1150.0, 140.0, 1241);
        eng.tick(1273, &mut out);
        assert_eq!(out.state, STATE_DRAG);
        assert_eq!(out.yaw, -1.0);
    }
}
