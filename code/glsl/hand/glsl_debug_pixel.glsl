// =====================================================================
// xmas · hand/glsl_debug —— 骨架小窗：手部骨架线 + 张开度条（不显示摄像头画面）
// ---------------------------------------------------------------------
// 输入 0：chopto_skel（21 × 3 的浮点图：第 0 行 x，第 1 行 y，第 2 行 v=有手）
//   x, y 已经是「跟随手的取景框」里的坐标（script_skel 负责跟随和自动放大），这里只管画。
// 配色和画面统一（M5）：骨架线冰蓝带一点辉光，关节银白；张开度条冰蓝→银白，
//   死区刻线是暗银色，目标刻线是亮白。圆角深蓝底，半透明。
// 左边 16:9 区域画骨架，右边竖条画张开度：
//   条的填充 = 归一化张开度（0 = 标定的握拳，1 = 标定的张开），两条细线 = 两端死区
//   条上的白色刻线 = 当前给 g 的目标（1 − 位置换算），没有手时条变暗
// Uniforms：
//   uBar  x = 归一化张开度 n（无手时 < 0）  y = 死区  z = 手的目标（1 = 握拳）  w = 模式（0 空格 1 手 2 保持 3 回树）
//   uLay  x = 面板宽  y = 面板高（像素）  z = 背景不透明度  w 未用
// =====================================================================

uniform vec4 uBar;
uniform vec4 uLay;

layout(location = 0) out vec4 fragColor;

const vec3 ICE    = vec3(0.55, 0.82, 1.00);   // 冰蓝
const vec3 SILVER = vec3(0.90, 0.94, 1.00);   // 银白
const vec3 BG     = vec3(0.015, 0.03, 0.055); // 深蓝底

vec2 J(int i, out float v)
{
    float x = texelFetch(sTD2DInputs[0], ivec2(i, 0), 0).r;
    float y = texelFetch(sTD2DInputs[0], ivec2(i, 1), 0).r;
    v = texelFetch(sTD2DInputs[0], ivec2(i, 2), 0).r;
    return vec2(x, y);
}

float SegDist(vec2 p, vec2 a, vec2 b)
{
    vec2 pa = p - a, ba = b - a;
    float h = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-6), 0.0, 1.0);
    return length(pa - ba * h);
}

float RoundBox(vec2 p, vec2 c, vec2 hs, float r)
{
    vec2 d = abs(p - c) - hs + r;
    return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0) - r;
}

const int BONES[42] = int[42](0,1, 1,2, 2,3, 3,4, 0,5, 5,6, 6,7, 7,8, 5,9, 9,10, 10,11, 11,12,
                              9,13, 13,14, 14,15, 15,16, 13,17, 17,18, 18,19, 19,20, 0,17);

void main()
{
    vec2 res = uTDOutputInfo.res.zw;
    vec2 px  = vUV.st * res;                       // 像素坐标，原点左下

    // 圆角面板
    float sd = RoundBox(px, res * 0.5, res * 0.5 - 0.5, 12.0);
    float shape = 1.0 - smoothstep(-0.5, 0.5, sd);
    if (shape <= 0.0) { fragColor = vec4(0.0); return; }
    vec3 col = BG;
    float alpha = clamp(uLay.z, 0.0, 1.0);
    // 细边：冰蓝，很淡
    col += ICE * 0.28 * (1.0 - smoothstep(0.0, 1.4, abs(sd + 1.0)));

    // ---- 骨架区：左侧 16:9 ----
    float pad = 10.0;
    vec2 a0 = vec2(pad, pad);
    vec2 sz = vec2(res.y - 2.0 * pad) * vec2(16.0 / 9.0, 1.0);
    vec2 q  = (px - a0) / sz;                       // 0..1（y 向上）
    if (all(greaterThanEqual(q, vec2(0.0))) && all(lessThanEqual(q, vec2(1.0)))) {
        // 骨架区底色略亮，四角留一点暗角
        vec2 e = abs(q - 0.5) * 2.0;
        col += ICE * 0.025 * (1.0 - dot(e, e) * 0.5);
        float v0;
        J(0, v0);
        if (v0 > 0.5) {
            vec2 p = q * sz;
            float dl = 1e9;
            for (int k = 0; k < 21; k++) {
                float va, vb;
                vec2 pa = J(BONES[2 * k], va) * sz;
                vec2 pb = J(BONES[2 * k + 1], vb) * sz;
                dl = min(dl, SegDist(p, pa, pb));
            }
            float dj = 1e9;
            for (int i = 0; i < 21; i++) {
                float vi;
                dj = min(dj, length(p - J(i, vi) * sz));
            }
            float glow  = exp(-dl / 5.0) * 0.30 + exp(-dj / 6.0) * 0.25;
            float line  = 1.0 - smoothstep(0.7, 1.7, dl);
            float joint = 1.0 - smoothstep(2.4, 3.4, dj);
            float ring  = (1.0 - smoothstep(0.6, 1.4, abs(dj - 5.0))) * 0.45;   // 关节外的细光圈
            col += ICE * glow;
            col = mix(col, ICE, line * 0.95);
            col = mix(col, ICE * 0.9, ring * (1.0 - joint));
            col = mix(col, SILVER, joint);
        }
    }

    // ---- 张开度条：右侧 ----
    float bx0 = a0.x + sz.x + 14.0, bx1 = res.x - pad;
    float by0 = pad, by1 = res.y - pad;
    float bsd = RoundBox(px, vec2(0.5 * (bx0 + bx1), 0.5 * (by0 + by1)), vec2(0.5 * (bx1 - bx0), 0.5 * (by1 - by0)), 4.0);
    if (bsd < 0.5) {
        float inside = 1.0 - smoothstep(-0.5, 0.5, bsd);
        float t = clamp((px.y - by0) / (by1 - by0), 0.0, 1.0);   // 0 底 = 握拳，1 顶 = 张开
        bool hand = uBar.x >= 0.0;
        vec3 c = BG * 2.2 + ICE * 0.05;
        if (hand && t <= clamp(uBar.x, 0.0, 1.0))
            c = mix(ICE * 0.55, SILVER, t);
        float dz = clamp(uBar.y, 0.0, 0.45);
        float tick = min(abs(t - dz), abs(t - (1.0 - dz))) * (by1 - by0);
        c = mix(c, SILVER * 0.45, 1.0 - smoothstep(0.4, 1.2, tick));
        // 目标刻线：目标 1（握拳）在底部，0（张开）在顶部
        float tt = dz + (1.0 - clamp(uBar.z, 0.0, 1.0)) * (1.0 - 2.0 * dz);
        float tl = abs(t - tt) * (by1 - by0);
        c = mix(c, vec3(1.0), (1.0 - smoothstep(0.8, 1.8, tl)) * (hand ? 1.0 : 0.35));
        col = mix(col, hand ? c : c * 0.6, inside);
    }

    alpha *= shape;
    fragColor = TDOutputSwizzle(vec4(col * alpha, alpha));
}
