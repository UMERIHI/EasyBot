use std::f32::consts::PI;

pub const BONE_PELVIS: u8 = 0;
pub const BONE_LEG_BACK: u8 = 1;
pub const BONE_LEG_FRONT: u8 = 2;
pub const BONE_TORSO: u8 = 3;
pub const BONE_ARM_BACK: u8 = 4;
pub const BONE_HEAD: u8 = 5;
pub const BONE_EYES: u8 = 6;
pub const BONE_ARM_FRONT: u8 = 7;
pub const BONE_MASK: u8 = 8;
pub const BONE_BAND: u8 = 9;
pub const BONE_CUP: u8 = 10;
pub const BONE_SQUARE_HOLD: u8 = 11;
pub const BONE_COUNT: usize = 12;

pub const CMD_MOVE: u8 = 0;
pub const CMD_LINE: u8 = 1;
pub const CMD_QUAD: u8 = 2;
pub const CMD_CUBIC: u8 = 3;
pub const CMD_CLOSE: u8 = 4;

pub const GRAD_LINEAR: u8 = 0;
pub const GRAD_RADIAL: u8 = 1;

#[repr(C)]
#[derive(Clone, Copy, Debug, Default)]
pub struct EbPathCmd {
    pub kind: u8,
    pub x1: f32,
    pub y1: f32,
    pub x2: f32,
    pub y2: f32,
    pub x3: f32,
    pub y3: f32,
}

#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct EbGradStop {
    pub offset: f32,
    pub r: f32,
    pub g: f32,
    pub b: f32,
    pub a: f32,
}

#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct EbGradientInfo {
    pub kind: u8,
    pub user_space: bool,
    pub x1: f32,
    pub y1: f32,
    pub x2: f32,
    pub y2: f32,
    pub r: f32,
}

#[derive(Clone, Debug)]
pub struct RigGradient {
    pub id: String,
    pub info: EbGradientInfo,
    pub stops: Vec<EbGradStop>,
}

#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct EbShapeInfo {
    pub bone_id: u8,
    pub has_fill: bool,
    pub fill_grad_idx: i32,
    pub fill_r: f32,
    pub fill_g: f32,
    pub fill_b: f32,
    pub fill_a: f32,
    pub has_stroke: bool,
    pub stroke_r: f32,
    pub stroke_g: f32,
    pub stroke_b: f32,
    pub stroke_a: f32,
    pub stroke_width: f32,
    pub line_cap: u8,
    pub line_join: u8,
}

#[derive(Clone, Debug)]
pub struct RigShape {
    pub info: EbShapeInfo,
    pub cmds: Vec<EbPathCmd>,
}

#[derive(Clone, Debug)]
pub struct EbRig {
    pub vb_x: f32,
    pub vb_y: f32,
    pub vb_w: f32,
    pub vb_h: f32,
    pub pivots: [(f32, f32); BONE_COUNT],
    pub pivot_set: [bool; BONE_COUNT],
    pub gradients: Vec<RigGradient>,
    pub shapes: Vec<RigShape>,
}

impl EbRig {
    pub fn parse_svg(svg: &str) -> Result<Self, String> {
        let mut rig = EbRig {
            vb_x: 0.0,
            vb_y: 0.0,
            vb_w: 200.0,
            vb_h: 240.0,
            pivots: [
                (102.0, 184.0), // pelvis
                (84.0, 185.0),  // leg_back
                (119.0, 185.0), // leg_front
                (102.0, 175.0), // torso
                (76.0, 148.0),  // arm_back
                (102.0, 140.0), // head
                (110.0, 108.0), // eyes
                (126.0, 148.0), // arm_front
                (100.0,149.0), (100.0,149.0), (100.0,149.0), (100.0,162.0),
            ],
            pivot_set: [false; BONE_COUNT],
            gradients: Vec::new(),
            shapes: Vec::new(),
        };

        let bytes = svg.as_bytes();
        let mut i = 0;
        let len = bytes.len();
        let mut group_stack: Vec<(u8, f32)> = vec![(BONE_TORSO, 1.0)];
        let mut skip_depth: usize = 0;
        let mut in_defs: usize = 0;
        let mut active_grad: Option<RigGradient> = None;

        while i < len {
            if bytes[i] != b'<' {
                i += 1;
                continue;
            }
            if svg[i..].starts_with("<!--") {
                if let Some(end) = svg[i + 4..].find("-->") {
                    i += 4 + end + 3;
                } else {
                    break;
                }
                continue;
            }
            if svg[i..].starts_with("<?") || svg[i..].starts_with("<!") {
                if let Some(end) = svg[i + 2..].find('>') {
                    i += 2 + end + 1;
                } else {
                    break;
                }
                continue;
            }

            let tag_end = match find_tag_end(svg, i + 1) {
                Some(e) => e,
                None => break,
            };
            let raw_tag = svg[i + 1..tag_end].trim();
            i = tag_end + 1;

            if raw_tag.is_empty() {
                continue;
            }
            if let Some(stripped) = raw_tag.strip_prefix('/') {
                let name = stripped.trim().to_ascii_lowercase();
                if name == "style" || name == "title" || name == "desc" {
                    skip_depth = skip_depth.saturating_sub(1);
                } else if name == "defs" {
                    in_defs = in_defs.saturating_sub(1);
                } else if name == "lineargradient" || name == "radialgradient" {
                    if let Some(g) = active_grad.take() {
                        if !g.id.is_empty() && !g.stops.is_empty() {
                            rig.gradients.push(g);
                        }
                    }
                } else if name == "g" && skip_depth == 0 && in_defs == 0 && group_stack.len() > 1 {
                    group_stack.pop();
                }
                continue;
            }

            let self_closing = raw_tag.ends_with('/');
            let tag_body = if self_closing {
                raw_tag[..raw_tag.len() - 1].trim()
            } else {
                raw_tag
            };

            let (tag_name, attrs) = parse_tag_and_attrs(tag_body);
            let tag_lower = tag_name.to_ascii_lowercase();

            if tag_lower == "style" || tag_lower == "title" || tag_lower == "desc" {
                if !self_closing {
                    skip_depth += 1;
                }
                continue;
            }
            if skip_depth > 0 {
                continue;
            }
            if tag_lower == "defs" {
                if !self_closing {
                    in_defs += 1;
                }
                continue;
            }

            // Parse gradients (inside or outside <defs>)
            if tag_lower == "lineargradient" {
                let id = attr(&attrs, "id").unwrap_or("").trim().to_string();
                let user_space = attr(&attrs, "gradientunits")
                    .map(|s| s.trim().eq_ignore_ascii_case("userspaceonuse"))
                    .unwrap_or(false);
                let x1 = attr(&attrs, "x1").map(|s| parse_percent_or_float(s, 0.0)).unwrap_or(0.0);
                let y1 = attr(&attrs, "y1").map(|s| parse_percent_or_float(s, 0.0)).unwrap_or(0.0);
                let x2 = attr(&attrs, "x2").map(|s| parse_percent_or_float(s, 1.0)).unwrap_or(1.0);
                let y2 = attr(&attrs, "y2").map(|s| parse_percent_or_float(s, 0.0)).unwrap_or(0.0);
                let g = RigGradient {
                    id,
                    info: EbGradientInfo { kind: GRAD_LINEAR, user_space, x1, y1, x2, y2, r: 0.0 },
                    stops: Vec::new(),
                };
                if !self_closing {
                    active_grad = Some(g);
                }
                continue;
            }
            if tag_lower == "radialgradient" {
                let id = attr(&attrs, "id").unwrap_or("").trim().to_string();
                let user_space = attr(&attrs, "gradientunits")
                    .map(|s| s.trim().eq_ignore_ascii_case("userspaceonuse"))
                    .unwrap_or(false);
                let cx = attr(&attrs, "cx").map(|s| parse_percent_or_float(s, 0.5)).unwrap_or(0.5);
                let cy = attr(&attrs, "cy").map(|s| parse_percent_or_float(s, 0.5)).unwrap_or(0.5);
                let r = attr(&attrs, "r").map(|s| parse_percent_or_float(s, 0.5)).unwrap_or(0.5);
                let fx = attr(&attrs, "fx").map(|s| parse_percent_or_float(s, cx)).unwrap_or(cx);
                let fy = attr(&attrs, "fy").map(|s| parse_percent_or_float(s, cy)).unwrap_or(cy);
                let g = RigGradient {
                    id,
                    info: EbGradientInfo { kind: GRAD_RADIAL, user_space, x1: cx, y1: cy, x2: fx, y2: fy, r },
                    stops: Vec::new(),
                };
                if !self_closing {
                    active_grad = Some(g);
                }
                continue;
            }
            if tag_lower == "stop" {
                if let Some(ref mut g) = active_grad {
                    let offset = attr(&attrs, "offset")
                        .map(|s| parse_percent_or_float(s, 0.0))
                        .unwrap_or(0.0)
                        .clamp(0.0, 1.0);
                    let mut stop_color = attr(&attrs, "stop-color").and_then(parse_color);
                    let mut stop_op = attr(&attrs, "stop-opacity")
                        .and_then(|s| s.trim().parse::<f32>().ok())
                        .unwrap_or(1.0)
                        .clamp(0.0, 1.0);
                    if let Some(style_str) = attr(&attrs, "style") {
                        for part in style_str.split(';') {
                            if let Some((k, v)) = part.split_once(':') {
                                let kl = k.trim().to_ascii_lowercase();
                                if kl == "stop-color" {
                                    stop_color = parse_color(v);
                                } else if kl == "stop-opacity" {
                                    if let Ok(o) = v.trim().parse::<f32>() {
                                        stop_op = o.clamp(0.0, 1.0);
                                    }
                                }
                            }
                        }
                    }
                    let (r, gc, b, a) = stop_color.unwrap_or((0.0, 0.0, 0.0, 1.0));
                    g.stops.push(EbGradStop { offset, r, g: gc, b, a: (a * stop_op).clamp(0.0, 1.0) });
                }
                continue;
            }

            if in_defs > 0 {
                continue;
            }

            match tag_lower.as_str() {
                "svg" => {
                    if let Some(vb) = attr(&attrs, "viewbox") {
                        let nums = parse_number_list(vb);
                        if nums.len() >= 4 && nums[2] > 0.0 && nums[3] > 0.0 {
                            rig.vb_x = nums[0];
                            rig.vb_y = nums[1];
                            rig.vb_w = nums[2];
                            rig.vb_h = nums[3];
                        }
                    } else if let (Some(w), Some(h)) = (attr(&attrs, "width"), attr(&attrs, "height")) {
                        if let (Some(wf), Some(hf)) = (parse_length(w), parse_length(h)) {
                            if wf > 0.0 && hf > 0.0 {
                                rig.vb_w = wf;
                                rig.vb_h = hf;
                            }
                        }
                    }
                }
                "g" => {
                    let (parent_bone, parent_op) = *group_stack.last().unwrap_or(&(BONE_TORSO, 1.0));
                    let bone_id = attr(&attrs, "id")
                        .and_then(bone_from_id)
                        .unwrap_or(parent_bone);
                    if let Some(piv) = attr(&attrs, "data-pivot") {
                        let nums = parse_number_list(piv);
                        if nums.len() >= 2 {
                            rig.pivots[bone_id as usize] = (nums[0], nums[1]);
                            rig.pivot_set[bone_id as usize] = true;
                        }
                    }
                    let op = attr(&attrs, "opacity")
                        .and_then(|s| s.trim().parse::<f32>().ok())
                        .unwrap_or(1.0)
                        .clamp(0.0, 1.0)
                        * parent_op;
                    if !self_closing {
                        group_stack.push((bone_id, op));
                    }
                }
                "path" | "rect" | "circle" | "ellipse" | "polygon" | "polyline" | "line" => {
                    let (bone_id, group_op) = *group_stack.last().unwrap_or(&(BONE_TORSO, 1.0));
                    let cmds = match tag_lower.as_str() {
                        "path" => attr(&attrs, "d").map(parse_svg_path).unwrap_or_default(),
                        "rect" => build_rect_cmds(&attrs),
                        "circle" => build_circle_cmds(&attrs),
                        "ellipse" => build_ellipse_cmds(&attrs),
                        "polygon" => build_poly_cmds(&attrs, true),
                        "polyline" => build_poly_cmds(&attrs, false),
                        "line" => build_line_cmds(&attrs),
                        _ => Vec::new(),
                    };
                    if !cmds.is_empty() {
                        let info = parse_shape_style(
                            bone_id,
                            group_op,
                            &attrs,
                            &rig.gradients,
                            tag_lower == "line" || tag_lower == "polyline",
                        );
                        if info.has_fill || info.has_stroke {
                            rig.shapes.push(RigShape { info, cmds });
                        }
                    }
                }
                _ => {}
            }
        }

        if rig.shapes.is_empty() {
            return Err("SVG contained no drawable shapes".to_string());
        }
        Ok(rig)
    }
}

fn parse_percent_or_float(s: &str, default: f32) -> f32 {
    let t = s.trim();
    if let Some(p) = t.strip_suffix('%') {
        p.trim().parse::<f32>().map(|v| v / 100.0).unwrap_or(default)
    } else {
        t.trim_end_matches("px").trim().parse::<f32>().unwrap_or(default)
    }
}

fn parse_url_id(s: &str) -> Option<&str> {
    let t = s.trim();
    let inner = t.strip_prefix("url(")?.strip_suffix(')')?.trim();
    let inner = inner.trim_matches(|c| c == '"' || c == '\'');
    inner.strip_prefix('#')
}

fn find_tag_end(s: &str, start: usize) -> Option<usize> {
    let bytes = s.as_bytes();
    let mut i = start;
    let mut quote: u8 = 0;
    while i < bytes.len() {
        let b = bytes[i];
        if quote != 0 {
            if b == quote {
                quote = 0;
            }
        } else if b == b'"' || b == b'\'' {
            quote = b;
        } else if b == b'>' {
            return Some(i);
        }
        i += 1;
    }
    None
}

fn parse_tag_and_attrs(body: &str) -> (&str, Vec<(String, String)>) {
    let bytes = body.as_bytes();
    let mut i = 0;
    while i < bytes.len() && !bytes[i].is_ascii_whitespace() {
        i += 1;
    }
    let name = &body[..i];
    let mut attrs = Vec::new();
    while i < bytes.len() {
        while i < bytes.len() && bytes[i].is_ascii_whitespace() {
            i += 1;
        }
        if i >= bytes.len() {
            break;
        }
        let key_start = i;
        while i < bytes.len() && !bytes[i].is_ascii_whitespace() && bytes[i] != b'=' {
            i += 1;
        }
        let key = body[key_start..i].to_ascii_lowercase();
        while i < bytes.len() && bytes[i].is_ascii_whitespace() {
            i += 1;
        }
        if i >= bytes.len() || bytes[i] != b'=' {
            continue;
        }
        i += 1;
        while i < bytes.len() && bytes[i].is_ascii_whitespace() {
            i += 1;
        }
        if i >= bytes.len() {
            break;
        }
        let val = if bytes[i] == b'"' || bytes[i] == b'\'' {
            let q = bytes[i];
            i += 1;
            let vs = i;
            while i < bytes.len() && bytes[i] != q {
                i += 1;
            }
            let v = &body[vs..i];
            if i < bytes.len() {
                i += 1;
            }
            v.to_string()
        } else {
            let vs = i;
            while i < bytes.len() && !bytes[i].is_ascii_whitespace() {
                i += 1;
            }
            body[vs..i].to_string()
        };
        if !key.is_empty() {
            attrs.push((key, val));
        }
    }
    (name, attrs)
}

fn attr<'a>(attrs: &'a [(String, String)], key: &str) -> Option<&'a str> {
    attrs.iter().find(|(k, _)| k == key).map(|(_, v)| v.as_str())
}

fn bone_from_id(id: &str) -> Option<u8> {
    match id.trim().to_ascii_lowercase().as_str() {
        "pelvis" | "hips" | "root" => Some(BONE_PELVIS),
        "leg_back" | "left_leg" | "leg_left" => Some(BONE_LEG_BACK),
        "leg_front" | "right_leg" | "leg_right" => Some(BONE_LEG_FRONT),
        "torso" | "body" | "chest" => Some(BONE_TORSO),
        "arm_back" | "left_arm" | "arm_left" => Some(BONE_ARM_BACK),
        "head" | "skull" => Some(BONE_HEAD),
        "mask" => Some(BONE_MASK),
        "band" => Some(BONE_BAND),
        "cup" => Some(BONE_CUP),
        "square_hold" => Some(BONE_SQUARE_HOLD),
        "eyes" | "face_eyes" => Some(BONE_EYES),
        "arm_front" | "right_arm" | "arm_right" | "weapon" => Some(BONE_ARM_FRONT),
        _ => None,
    }
}

fn parse_length(s: &str) -> Option<f32> {
    let t = s.trim().trim_end_matches("px").trim();
    t.parse::<f32>().ok()
}

fn parse_number_list(s: &str) -> Vec<f32> {
    let mut out = Vec::new();
    let bytes = s.as_bytes();
    let mut i = 0;
    while i < bytes.len() {
        while i < bytes.len() && (bytes[i].is_ascii_whitespace() || bytes[i] == b',') {
            i += 1;
        }
        if i >= bytes.len() {
            break;
        }
        if let Some((v, next)) = parse_next_float(s, i) {
            out.push(v);
            i = next;
        } else {
            i += 1;
        }
    }
    out
}

fn parse_next_float(s: &str, start: usize) -> Option<(f32, usize)> {
    let bytes = s.as_bytes();
    let mut i = start;
    while i < bytes.len() && (bytes[i].is_ascii_whitespace() || bytes[i] == b',') {
        i += 1;
    }
    if i >= bytes.len() {
        return None;
    }
    let num_start = i;
    if bytes[i] == b'+' || bytes[i] == b'-' {
        i += 1;
    }
    let mut has_digit = false;
    while i < bytes.len() && bytes[i].is_ascii_digit() {
        has_digit = true;
        i += 1;
    }
    if i < bytes.len() && bytes[i] == b'.' {
        i += 1;
        while i < bytes.len() && bytes[i].is_ascii_digit() {
            has_digit = true;
            i += 1;
        }
    }
    if !has_digit {
        return None;
    }
    if i < bytes.len() && (bytes[i] == b'e' || bytes[i] == b'E') {
        let e_pos = i;
        i += 1;
        if i < bytes.len() && (bytes[i] == b'+' || bytes[i] == b'-') {
            i += 1;
        }
        let mut exp_digits = false;
        while i < bytes.len() && bytes[i].is_ascii_digit() {
            exp_digits = true;
            i += 1;
        }
        if !exp_digits {
            i = e_pos;
        }
    }
    s[num_start..i].parse::<f32>().ok().map(|v| (v, i))
}

fn parse_color(raw: &str) -> Option<(f32, f32, f32, f32)> {
    let s = raw.trim().to_ascii_lowercase();
    if s.is_empty() || s == "none" || s == "transparent" {
        return None;
    }
    if let Some(hex) = s.strip_prefix('#') {
        let h = hex.as_bytes();
        match h.len() {
            3 => {
                let r = hex_digit(h[0])? * 17;
                let g = hex_digit(h[1])? * 17;
                let b = hex_digit(h[2])? * 17;
                return Some((r as f32 / 255.0, g as f32 / 255.0, b as f32 / 255.0, 1.0));
            }
            6 => {
                let r = u8::from_str_radix(&hex[0..2], 16).ok()?;
                let g = u8::from_str_radix(&hex[2..4], 16).ok()?;
                let b = u8::from_str_radix(&hex[4..6], 16).ok()?;
                return Some((r as f32 / 255.0, g as f32 / 255.0, b as f32 / 255.0, 1.0));
            }
            8 => {
                let r = u8::from_str_radix(&hex[0..2], 16).ok()?;
                let g = u8::from_str_radix(&hex[2..4], 16).ok()?;
                let b = u8::from_str_radix(&hex[4..6], 16).ok()?;
                let a = u8::from_str_radix(&hex[6..8], 16).ok()?;
                return Some((r as f32 / 255.0, g as f32 / 255.0, b as f32 / 255.0, a as f32 / 255.0));
            }
            _ => return None,
        }
    }
    if let Some(inner) = s.strip_prefix("rgb(").and_then(|x| x.strip_suffix(')')) {
        let n = parse_number_list(inner);
        if n.len() >= 3 {
            return Some((
                (n[0] / 255.0).clamp(0.0, 1.0),
                (n[1] / 255.0).clamp(0.0, 1.0),
                (n[2] / 255.0).clamp(0.0, 1.0),
                1.0,
            ));
        }
    }
    if let Some(inner) = s.strip_prefix("rgba(").and_then(|x| x.strip_suffix(')')) {
        let n = parse_number_list(inner);
        if n.len() >= 4 {
            return Some((
                (n[0] / 255.0).clamp(0.0, 1.0),
                (n[1] / 255.0).clamp(0.0, 1.0),
                (n[2] / 255.0).clamp(0.0, 1.0),
                n[3].clamp(0.0, 1.0),
            ));
        }
    }
    match s.as_str() {
        "black" => Some((0.0, 0.0, 0.0, 1.0)),
        "white" => Some((1.0, 1.0, 1.0, 1.0)),
        "red" => Some((1.0, 0.0, 0.0, 1.0)),
        "green" => Some((0.0, 0.5, 0.0, 1.0)),
        "blue" => Some((0.0, 0.0, 1.0, 1.0)),
        "gray" | "grey" => Some((0.5, 0.5, 0.5, 1.0)),
        "yellow" => Some((1.0, 1.0, 0.0, 1.0)),
        "orange" => Some((1.0, 0.647, 0.0, 1.0)),
        "cyan" => Some((0.0, 1.0, 1.0, 1.0)),
        "purple" => Some((0.5, 0.0, 0.5, 1.0)),
        _ => None,
    }
}

fn hex_digit(b: u8) -> Option<u8> {
    match b {
        b'0'..=b'9' => Some(b - b'0'),
        b'a'..=b'f' => Some(b - b'a' + 10),
        b'A'..=b'F' => Some(b - b'A' + 10),
        _ => None,
    }
}

fn parse_shape_style(
    bone_id: u8,
    group_op: f32,
    attrs: &[(String, String)],
    gradients: &[RigGradient],
    default_no_fill: bool,
) -> EbShapeInfo {
    let op = attr(attrs, "opacity")
        .and_then(|s| s.trim().parse::<f32>().ok())
        .unwrap_or(1.0)
        .clamp(0.0, 1.0)
        * group_op;
    let fill_op = attr(attrs, "fill-opacity")
        .and_then(|s| s.trim().parse::<f32>().ok())
        .unwrap_or(1.0)
        .clamp(0.0, 1.0)
        * op;
    let stroke_op = attr(attrs, "stroke-opacity")
        .and_then(|s| s.trim().parse::<f32>().ok())
        .unwrap_or(1.0)
        .clamp(0.0, 1.0)
        * op;

    let mut fill_grad_idx: i32 = -1;
    let mut has_fill = false;
    let mut fr = 0.0_f32;
    let mut fg = 0.0_f32;
    let mut fb = 0.0_f32;
    let mut fa = 0.0_f32;

    match attr(attrs, "fill") {
        Some(f) => {
            if let Some(gid) = parse_url_id(f) {
                if let Some(pos) = gradients.iter().position(|g| g.id == gid) {
                    if fill_op > 0.001 {
                        has_fill = true;
                        fill_grad_idx = pos as i32;
                        fa = fill_op;
                    }
                }
            } else if let Some((r, g, b, a)) = parse_color(f) {
                if a * fill_op > 0.001 {
                    has_fill = true;
                    fr = r;
                    fg = g;
                    fb = b;
                    fa = a * fill_op;
                }
            }
        }
        None => {
            if !default_no_fill && fill_op > 0.001 {
                has_fill = true;
                fa = fill_op;
            }
        }
    }

    let stroke = attr(attrs, "stroke").and_then(parse_color);
    let stroke_width = attr(attrs, "stroke-width")
        .and_then(parse_length)
        .unwrap_or(1.0);
    let line_cap = match attr(attrs, "stroke-linecap").map(|s| s.trim().to_ascii_lowercase()).as_deref() {
        Some("round") => 1,
        Some("square") => 2,
        _ => 0,
    };
    let line_join = match attr(attrs, "stroke-linejoin").map(|s| s.trim().to_ascii_lowercase()).as_deref() {
        Some("round") => 1,
        Some("bevel") => 2,
        _ => 0,
    };

    let (has_stroke, sr, sg, sb, sa) = match stroke {
        Some((r, g, b, a)) if a * stroke_op > 0.001 && stroke_width > 0.0 => (true, r, g, b, a * stroke_op),
        _ => (false, 0.0, 0.0, 0.0, 0.0),
    };

    EbShapeInfo {
        bone_id,
        has_fill,
        fill_grad_idx,
        fill_r: fr,
        fill_g: fg,
        fill_b: fb,
        fill_a: fa,
        has_stroke,
        stroke_r: sr,
        stroke_g: sg,
        stroke_b: sb,
        stroke_a: sa,
        stroke_width,
        line_cap,
        line_join,
    }
}

fn cmd_move(x: f32, y: f32) -> EbPathCmd {
    EbPathCmd { kind: CMD_MOVE, x1: x, y1: y, ..Default::default() }
}
fn cmd_line(x: f32, y: f32) -> EbPathCmd {
    EbPathCmd { kind: CMD_LINE, x1: x, y1: y, ..Default::default() }
}
fn cmd_quad(cx: f32, cy: f32, x: f32, y: f32) -> EbPathCmd {
    EbPathCmd { kind: CMD_QUAD, x1: cx, y1: cy, x2: x, y2: y, ..Default::default() }
}
fn cmd_cubic(c1x: f32, c1y: f32, c2x: f32, c2y: f32, x: f32, y: f32) -> EbPathCmd {
    EbPathCmd { kind: CMD_CUBIC, x1: c1x, y1: c1y, x2: c2x, y2: c2y, x3: x, y3: y }
}
fn cmd_close() -> EbPathCmd {
    EbPathCmd { kind: CMD_CLOSE, ..Default::default() }
}

fn build_rect_cmds(attrs: &[(String, String)]) -> Vec<EbPathCmd> {
    let x = attr(attrs, "x").and_then(parse_length).unwrap_or(0.0);
    let y = attr(attrs, "y").and_then(parse_length).unwrap_or(0.0);
    let w = attr(attrs, "width").and_then(parse_length).unwrap_or(0.0);
    let h = attr(attrs, "height").and_then(parse_length).unwrap_or(0.0);
    if w <= 0.0 || h <= 0.0 {
        return Vec::new();
    }
    let rx_raw = attr(attrs, "rx").and_then(parse_length);
    let ry_raw = attr(attrs, "ry").and_then(parse_length);
    let rx = rx_raw.or(ry_raw).unwrap_or(0.0).min(w * 0.5).max(0.0);
    let ry = ry_raw.or(rx_raw).unwrap_or(0.0).min(h * 0.5).max(0.0);

    if rx <= 0.001 || ry <= 0.001 {
        return vec![
            cmd_move(x, y),
            cmd_line(x + w, y),
            cmd_line(x + w, y + h),
            cmd_line(x, y + h),
            cmd_close(),
        ];
    }
    let k = 0.55228475_f32;
    let kx = rx * k;
    let ky = ry * k;
    vec![
        cmd_move(x + rx, y),
        cmd_line(x + w - rx, y),
        cmd_cubic(x + w - rx + kx, y, x + w, y + ry - ky, x + w, y + ry),
        cmd_line(x + w, y + h - ry),
        cmd_cubic(x + w, y + h - ry + ky, x + w - rx + kx, y + h, x + w - rx, y + h),
        cmd_line(x + rx, y + h),
        cmd_cubic(x + rx - kx, y + h, x, y + h - ry + ky, x, y + h - ry),
        cmd_line(x, y + ry),
        cmd_cubic(x, y + ry - ky, x + rx - kx, y, x + rx, y),
        cmd_close(),
    ]
}

fn build_ellipse_from_center(cx: f32, cy: f32, rx: f32, ry: f32) -> Vec<EbPathCmd> {
    if rx <= 0.0 || ry <= 0.0 {
        return Vec::new();
    }
    let k = 0.55228475_f32;
    let kx = rx * k;
    let ky = ry * k;
    vec![
        cmd_move(cx + rx, cy),
        cmd_cubic(cx + rx, cy + ky, cx + kx, cy + ry, cx, cy + ry),
        cmd_cubic(cx - kx, cy + ry, cx - rx, cy + ky, cx - rx, cy),
        cmd_cubic(cx - rx, cy - ky, cx - kx, cy - ry, cx, cy - ry),
        cmd_cubic(cx + kx, cy - ry, cx + rx, cy - ky, cx + rx, cy),
        cmd_close(),
    ]
}

fn build_circle_cmds(attrs: &[(String, String)]) -> Vec<EbPathCmd> {
    let cx = attr(attrs, "cx").and_then(parse_length).unwrap_or(0.0);
    let cy = attr(attrs, "cy").and_then(parse_length).unwrap_or(0.0);
    let r = attr(attrs, "r").and_then(parse_length).unwrap_or(0.0);
    build_ellipse_from_center(cx, cy, r, r)
}

fn build_ellipse_cmds(attrs: &[(String, String)]) -> Vec<EbPathCmd> {
    let cx = attr(attrs, "cx").and_then(parse_length).unwrap_or(0.0);
    let cy = attr(attrs, "cy").and_then(parse_length).unwrap_or(0.0);
    let rx = attr(attrs, "rx").and_then(parse_length).unwrap_or(0.0);
    let ry = attr(attrs, "ry").and_then(parse_length).unwrap_or(0.0);
    build_ellipse_from_center(cx, cy, rx, ry)
}

fn build_poly_cmds(attrs: &[(String, String)], close: bool) -> Vec<EbPathCmd> {
    let pts = attr(attrs, "points").map(parse_number_list).unwrap_or_default();
    if pts.len() < 4 {
        return Vec::new();
    }
    let mut cmds = Vec::with_capacity(pts.len() / 2 + 1);
    cmds.push(cmd_move(pts[0], pts[1]));
    let mut j = 2;
    while j + 1 < pts.len() {
        cmds.push(cmd_line(pts[j], pts[j + 1]));
        j += 2;
    }
    if close {
        cmds.push(cmd_close());
    }
    cmds
}

fn build_line_cmds(attrs: &[(String, String)]) -> Vec<EbPathCmd> {
    let x1 = attr(attrs, "x1").and_then(parse_length).unwrap_or(0.0);
    let y1 = attr(attrs, "y1").and_then(parse_length).unwrap_or(0.0);
    let x2 = attr(attrs, "x2").and_then(parse_length).unwrap_or(0.0);
    let y2 = attr(attrs, "y2").and_then(parse_length).unwrap_or(0.0);
    vec![cmd_move(x1, y1), cmd_line(x2, y2)]
}

fn parse_svg_path(d: &str) -> Vec<EbPathCmd> {
    let bytes = d.as_bytes();
    let mut i = 0;
    let mut cmds = Vec::new();
    let mut cx = 0.0_f32;
    let mut cy = 0.0_f32;
    let mut sx = 0.0_f32;
    let mut sy = 0.0_f32;
    let mut last_ctrl: Option<(f32, f32)> = None;
    let mut last_cmd: u8 = 0;
    let mut cur_cmd: u8 = 0;

    while i < bytes.len() {
        while i < bytes.len() && (bytes[i].is_ascii_whitespace() || bytes[i] == b',') {
            i += 1;
        }
        if i >= bytes.len() {
            break;
        }
        if bytes[i].is_ascii_alphabetic() {
            cur_cmd = bytes[i];
            i += 1;
        } else if cur_cmd == 0 {
            i += 1;
            continue;
        }

        match cur_cmd {
            b'M' | b'm' => {
                if let Some((x, i1)) = parse_next_float(d, i) {
                    if let Some((y, i2)) = parse_next_float(d, i1) {
                        i = i2;
                        if cur_cmd == b'm' {
                            cx += x;
                            cy += y;
                        } else {
                            cx = x;
                            cy = y;
                        }
                        sx = cx;
                        sy = cy;
                        cmds.push(cmd_move(cx, cy));
                        last_ctrl = None;
                        last_cmd = cur_cmd;
                        cur_cmd = if cur_cmd == b'm' { b'l' } else { b'L' };
                        continue;
                    }
                }
                break;
            }
            b'L' | b'l' => {
                if let Some((x, i1)) = parse_next_float(d, i) {
                    if let Some((y, i2)) = parse_next_float(d, i1) {
                        i = i2;
                        if cur_cmd == b'l' { cx += x; cy += y; } else { cx = x; cy = y; }
                        cmds.push(cmd_line(cx, cy));
                        last_ctrl = None;
                        last_cmd = cur_cmd;
                        continue;
                    }
                }
                break;
            }
            b'H' | b'h' => {
                if let Some((x, i1)) = parse_next_float(d, i) {
                    i = i1;
                    if cur_cmd == b'h' { cx += x; } else { cx = x; }
                    cmds.push(cmd_line(cx, cy));
                    last_ctrl = None;
                    last_cmd = cur_cmd;
                    continue;
                }
                break;
            }
            b'V' | b'v' => {
                if let Some((y, i1)) = parse_next_float(d, i) {
                    i = i1;
                    if cur_cmd == b'v' { cy += y; } else { cy = y; }
                    cmds.push(cmd_line(cx, cy));
                    last_ctrl = None;
                    last_cmd = cur_cmd;
                    continue;
                }
                break;
            }
            b'C' | b'c' => {
                if let Some((x1, i1)) = parse_next_float(d, i) {
                    if let Some((y1, i2)) = parse_next_float(d, i1) {
                        if let Some((x2, i3)) = parse_next_float(d, i2) {
                            if let Some((y2, i4)) = parse_next_float(d, i3) {
                                if let Some((x, i5)) = parse_next_float(d, i4) {
                                    if let Some((y, i6)) = parse_next_float(d, i5) {
                                        i = i6;
                                        let (ax1, ay1, ax2, ay2, ax, ay) = if cur_cmd == b'c' {
                                            (cx + x1, cy + y1, cx + x2, cy + y2, cx + x, cy + y)
                                        } else {
                                            (x1, y1, x2, y2, x, y)
                                        };
                                        cmds.push(cmd_cubic(ax1, ay1, ax2, ay2, ax, ay));
                                        last_ctrl = Some((ax2, ay2));
                                        cx = ax;
                                        cy = ay;
                                        last_cmd = cur_cmd;
                                        continue;
                                    }
                                }
                            }
                        }
                    }
                }
                break;
            }
            b'S' | b's' => {
                if let Some((x2, i1)) = parse_next_float(d, i) {
                    if let Some((y2, i2)) = parse_next_float(d, i1) {
                        if let Some((x, i3)) = parse_next_float(d, i2) {
                            if let Some((y, i4)) = parse_next_float(d, i3) {
                                i = i4;
                                let (ax1, ay1) = match last_ctrl {
                                    Some((lx, ly)) if matches!(last_cmd, b'C' | b'c' | b'S' | b's') => (2.0 * cx - lx, 2.0 * cy - ly),
                                    _ => (cx, cy),
                                };
                                let (ax2, ay2, ax, ay) = if cur_cmd == b's' {
                                    (cx + x2, cy + y2, cx + x, cy + y)
                                } else {
                                    (x2, y2, x, y)
                                };
                                cmds.push(cmd_cubic(ax1, ay1, ax2, ay2, ax, ay));
                                last_ctrl = Some((ax2, ay2));
                                cx = ax;
                                cy = ay;
                                last_cmd = cur_cmd;
                                continue;
                            }
                        }
                    }
                }
                break;
            }
            b'Q' | b'q' => {
                if let Some((x1, i1)) = parse_next_float(d, i) {
                    if let Some((y1, i2)) = parse_next_float(d, i1) {
                        if let Some((x, i3)) = parse_next_float(d, i2) {
                            if let Some((y, i4)) = parse_next_float(d, i3) {
                                i = i4;
                                let (ax1, ay1, ax, ay) = if cur_cmd == b'q' {
                                    (cx + x1, cy + y1, cx + x, cy + y)
                                } else {
                                    (x1, y1, x, y)
                                };
                                cmds.push(cmd_quad(ax1, ay1, ax, ay));
                                last_ctrl = Some((ax1, ay1));
                                cx = ax;
                                cy = ay;
                                last_cmd = cur_cmd;
                                continue;
                            }
                        }
                    }
                }
                break;
            }
            b'T' | b't' => {
                if let Some((x, i1)) = parse_next_float(d, i) {
                    if let Some((y, i2)) = parse_next_float(d, i1) {
                        i = i2;
                        let (ax1, ay1) = match last_ctrl {
                            Some((lx, ly)) if matches!(last_cmd, b'Q' | b'q' | b'T' | b't') => (2.0 * cx - lx, 2.0 * cy - ly),
                            _ => (cx, cy),
                        };
                        let (ax, ay) = if cur_cmd == b't' { (cx + x, cy + y) } else { (x, y) };
                        cmds.push(cmd_quad(ax1, ay1, ax, ay));
                        last_ctrl = Some((ax1, ay1));
                        cx = ax;
                        cy = ay;
                        last_cmd = cur_cmd;
                        continue;
                    }
                }
                break;
            }
            b'A' | b'a' => {
                if let Some((rx, i1)) = parse_next_float(d, i) {
                    if let Some((ry, i2)) = parse_next_float(d, i1) {
                        if let Some((rot, i3)) = parse_next_float(d, i2) {
                            if let Some((large_arc, i4)) = parse_next_float(d, i3) {
                                if let Some((sweep, i5)) = parse_next_float(d, i4) {
                                    if let Some((x, i6)) = parse_next_float(d, i5) {
                                        if let Some((y, i7)) = parse_next_float(d, i6) {
                                            i = i7;
                                            let (ax, ay) = if cur_cmd == b'a' { (cx + x, cy + y) } else { (x, y) };
                                            arc_to_cubics(cx, cy, rx, ry, rot, large_arc != 0.0, sweep != 0.0, ax, ay, &mut cmds);
                                            cx = ax;
                                            cy = ay;
                                            last_ctrl = None;
                                            last_cmd = cur_cmd;
                                            continue;
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                break;
            }
            b'Z' | b'z' => {
                cmds.push(cmd_close());
                cx = sx;
                cy = sy;
                last_ctrl = None;
                last_cmd = cur_cmd;
                cur_cmd = 0;
            }
            _ => {
                cur_cmd = 0;
            }
        }
    }
    cmds
}

#[allow(clippy::too_many_arguments)]
fn arc_to_cubics(
    x1: f32, y1: f32,
    mut rx: f32, mut ry: f32,
    phi_deg: f32,
    large_arc: bool, sweep: bool,
    x2: f32, y2: f32,
    out: &mut Vec<EbPathCmd>,
) {
    if (x1 - x2).abs() < 1e-4 && (y1 - y2).abs() < 1e-4 {
        return;
    }
    rx = rx.abs();
    ry = ry.abs();
    if rx < 1e-4 || ry < 1e-4 {
        out.push(cmd_line(x2, y2));
        return;
    }
    let phi = phi_deg * PI / 180.0;
    let cos_p = phi.cos();
    let sin_p = phi.sin();
    let dx2 = (x1 - x2) * 0.5;
    let dy2 = (y1 - y2) * 0.5;
    let x1p = cos_p * dx2 + sin_p * dy2;
    let y1p = -sin_p * dx2 + cos_p * dy2;

    let lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry);
    if lambda > 1.0 {
        let s = lambda.sqrt();
        rx *= s;
        ry *= s;
    }
    let rx2 = rx * rx;
    let ry2 = ry * ry;
    let num = (rx2 * ry2 - rx2 * y1p * y1p - ry2 * x1p * x1p).max(0.0);
    let den = (rx2 * y1p * y1p + ry2 * x1p * x1p).max(1e-6);
    let coef = (num / den).sqrt() * if large_arc == sweep { -1.0 } else { 1.0 };
    let cxp = coef * (rx * y1p / ry);
    let cyp = coef * (-ry * x1p / rx);
    let cx = cos_p * cxp - sin_p * cyp + (x1 + x2) * 0.5;
    let cy = sin_p * cxp + cos_p * cyp + (y1 + y2) * 0.5;

    let angle = |ux: f32, uy: f32, vx: f32, vy: f32| -> f32 {
        let dot = ux * vx + uy * vy;
        let len = ((ux * ux + uy * uy) * (vx * vx + vy * vy)).sqrt().max(1e-6);
        let mut a = (dot / len).clamp(-1.0, 1.0).acos();
        if ux * vy - uy * vx < 0.0 {
            a = -a;
        }
        a
    };

    let t1 = angle(1.0, 0.0, (x1p - cxp) / rx, (y1p - cyp) / ry);
    let mut dt = angle((x1p - cxp) / rx, (y1p - cyp) / ry, (-x1p - cxp) / rx, (-y1p - cyp) / ry);
    if !sweep && dt > 0.0 {
        dt -= 2.0 * PI;
    } else if sweep && dt < 0.0 {
        dt += 2.0 * PI;
    }
    let segs = ((dt.abs() / (PI * 0.5)).ceil() as usize).max(1);
    let delta = dt / segs as f32;
    let alpha = (4.0 / 3.0) * (delta * 0.25).tan();

    for s in 0..segs {
        let a1 = t1 + s as f32 * delta;
        let a2 = a1 + delta;
        let (c1, s1) = (a1.cos(), a1.sin());
        let (c2, s2) = (a2.cos(), a2.sin());
        let map = |px: f32, py: f32| -> (f32, f32) {
            let ex = rx * px;
            let ey = ry * py;
            (cx + cos_p * ex - sin_p * ey, cy + sin_p * ex + cos_p * ey)
        };
        let (cp1x, cp1y) = map(c1 - alpha * s1, s1 + alpha * c1);
        let (cp2x, cp2y) = map(c2 + alpha * s2, s2 - alpha * c2);
        let (ex, ey) = map(c2, s2);
        out.push(cmd_cubic(cp1x, cp1y, cp2x, cp2y, ex, ey));
    }
}
