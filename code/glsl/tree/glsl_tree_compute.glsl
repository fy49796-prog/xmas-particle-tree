// =====================================================================
// xmas · tree —— 树形态点云（目标 A）
// ---------------------------------------------------------------------
// 每个点算一次（参数不变就不重算）。写出：
//   P          树上的位置（世界坐标，树底 y = 0，树顶 y = H）
//   Color      基础颜色 × 亮度（HDR，加法混合用）
//   PointScale 尺寸倍数
//   Treeinfo   x = 高度 t (0..1)  y = 种类 kind  z = 径向比例 r/rOut  w = 随机数
//              后面的里程碑用：t 决定聚拢延迟，kind 决定闪烁 / 流光
// kind: 0 螺旋臂  1 外轮廓  2 内部填充  3 闪烁点  4 地面光池  5 光带  6 顶星  7 雪
//   光带：Treeinfo.z = 2 + 光带编号(0/1) + 沿弧长位置(0..1)   雪：Treeinfo = (下落速度, 7, 横飘幅度, rnd)
// 点的顺序：树主体 | 光带 | 顶星 1 个 | 雪（最多 uExtra.y 个，材质按 Snowamount 显示一部分）
//
// Uniforms（GLSL POP 的 Vectors 页，自动声明）：
//   uCount  x = 树主体点数  y = 光带点数  z = 总点数  w = 种子
//   uShape  x = 树高 H  y = 底部半径 R  z = 螺旋臂条数  w = 螺旋臂圈数 k
//   uShape2 x = 光带圈数  y = 半径指数（1.1）  z = 分层感  w = 抖动强度
//   uMix    x = 螺旋臂比例  y = 外轮廓比例  z = 内部填充比例  w = 地面光池比例
//   uLook   x = 单点亮度  y = 光带亮度  z = 闪烁点比例  w = 浅青点缀比例
//   uExtra  x = 顶星点数（1）  y = 雪的最大点数  z = 雪的基础亮度  w 未用
// 安全：所有除法有下限，pow 的底数 clamp 到 >= 0。
// =====================================================================

const float TAU = 6.28318530718;

uint pcg(uint v)
{
    uint s = v * 747796405u + 2891336453u;
    uint w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u;
    return (w >> 22u) ^ w;
}
float h01(uint v) { return float(pcg(v)) * (1.0 / 4294967295.0); }

// 高斯随机（Box-Muller）
vec2 gauss2(uint s)
{
    float u1 = max(h01(s), 1e-7);
    float u2 = h01(s ^ 0x9E3779B9u);
    float r  = sqrt(-2.0 * log(u1));
    return r * vec2(cos(TAU * u2), sin(TAU * u2));
}

// 树的外轮廓半径：r(t) = R · (1 − t)^a，再叠一点分层（每层下沿外扩）
float ROut(float t, float tierAmt)
{
    float H = uShape.x;
    float R = uShape.y;
    float base = R * pow(clamp(1.0 - t, 0.0, 1.0), uShape2.y);
    // 分层：层数随高度略减；s = 层内位置（0 = 层下沿，1 = 层上沿）
    float layers = 7.0;
    float s = fract(t * layers);
    float tier = 1.0 - tierAmt * pow(s, 0.85);
    return base * tier;
}

void main()
{
    const uint id = TDIndex();
    if (id >= TDNumElements())
        return;

    float H      = max(uShape.x, 0.1);
    float R      = max(uShape.y, 0.05);
    float nBody  = max(uCount.x, 1.0);
    float nRib   = max(uCount.y, 0.0);
    float nStar  = max(uExtra.x, 0.0);
    float nSnow  = max(uExtra.y, 0.0);
    uint  seed   = uint(uCount.w) * 7919u;
    uint  u      = id * 16u + seed;

    // 冰蓝 / 银白 / 浅青
    const vec3 ICE    = vec3(0.561, 0.827, 1.000);   // #8FD3FF
    const vec3 SILVER = vec3(0.918, 0.957, 1.000);   // #EAF4FF
    const vec3 CYAN   = vec3(0.749, 0.965, 1.000);   // #BFF6FF

    float fid  = float(id);
    float rnd  = h01(u + 1u);
    float kind;
    float t;
    vec3  pos;
    float bright;
    float size = 0.75 + 0.5 * h01(u + 2u) + 1.1 * pow(h01(u + 3u), 10.0);
    float q;                     // 径向比例
    float tierAmt = clamp(uShape2.z, 0.0, 0.5);
    float jit = max(uShape2.w, 0.0);

    if (fid < nBody) {
        // ---------------- 树主体 ----------------
        float pick = h01(u + 4u);
        float aArm  = uMix.x;
        float aOut  = aArm + uMix.y;
        float aFill = aOut + uMix.z;
        float aGnd  = aFill + uMix.w;

        if (pick < aArm) {
            // 螺旋臂：θ = k·t·2π + 臂偏移
            kind = 0.0;
            float arms = max(floor(uShape.z + 0.5), 1.0);
            float arm  = floor(h01(u + 5u) * arms);
            // 底部弧长更长 → 底部多放点（pdf ∝ (1−t)^0.6），再混一点均匀
            float uu = h01(u + 6u);
            t = (h01(u + 7u) < 0.8) ? 1.0 - pow(1.0 - uu, 1.0 / 1.6) : uu;
            t = clamp(t, 0.0, 0.995);
            float th = uShape.w * t * TAU + arm * TAU / arms;
            float rO = ROut(t, 0.0);
            // 臂芯很细 + 一圈稀薄的晕
            float wide = step(h01(u + 8u), 0.35);
            float sig  = mix(0.006, 0.030, wide) * mix(0.35, 1.0, 1.0 - t) * jit;
            vec2  g    = gauss2(u + 9u);
            float gy   = gauss2(u + 10u).x;
            float r    = max(rO * 0.93 + g.x * sig, 0.0);
            th += g.y * sig / max(r, 0.05);
            pos = vec3(r * cos(th), t * H + gy * sig * 0.6, r * sin(th));
            q = clamp(r / max(ROut(t, 0.0), 1e-3), 0.0, 1.2);
            // 沿臂的亮度断断续续（像星流，不是一根实心的绳）
            float ph   = t * (5.0 + arm * 0.7) + h01(uint(arm) * 31u + 7u) * 6.0;
            float flow = 0.5 + 0.5 * sin(ph * TAU * 0.5) * sin(ph * TAU * 0.23 + 1.3);
            bright = mix(0.55, 0.30, wide) * mix(0.25, 1.0, flow * flow);
        }
        else if (pick < aOut) {
            // 外轮廓：由很多下垂的细枝组成，枝尖落在轮廓上（越靠枝尖越密）
            // → 轮廓是一圈羽毛状的边，不是光滑的圆锥面
            kind = 1.0;
            const float NB = 1800.0;
            uint  b   = uint(floor(h01(u + 20u) * NB));
            uint  ub  = b * 8u + 0x51A5u;
            // 枝的高度：pdf ∝ (1−t)，再向层中心收一点（分层 / 轮生的节奏）
            float tb  = 1.0 - sqrt(1.0 - h01(ub + 1u));
            float L   = 9.0;
            float tq  = (floor(tb * L) + 0.5) / L;
            tb = clamp(mix(tb, tq, clamp(tierAmt * 2.2, 0.0, 0.9)), 0.015, 0.975);
            float phi = float(b) * 2.39996323 + (h01(ub + 2u) - 0.5) * 0.6;
            float tipR  = ROut(tb, 0.0) * (0.80 + 0.26 * pow(h01(ub + 3u), 0.6));
            float rootR = tipR * 0.10;
            float rise  = tipR * (0.20 + 0.15 * h01(ub + 4u));      // 枝根比枝尖高（下垂）
            float bend  = (h01(ub + 5u) - 0.5) * 0.35;               // 枝在水平面里稍微弯
            // 点沿枝分布，偏向枝尖
            float s  = pow(h01(u + 21u), 0.7);
            float r0 = mix(rootR, tipR, s);
            float y0 = tb * H + rise * (1.0 - pow(s, 1.6));
            float th = phi + bend * s * s;
            float sig = (0.004 + 0.020 * s) * jit;
            vec2  g   = gauss2(u + 9u);
            float r   = max(r0 + g.x * sig, 0.0);
            th += g.y * sig / max(r, 0.04);
            pos = vec3(r * cos(th), y0 + gauss2(u + 10u).x * sig, r * sin(th));
            t = clamp(y0 / H, 0.0, 1.0);
            q = clamp(r / max(ROut(t, 0.0), 1e-3), 0.0, 1.2);
            bright = mix(0.30, 0.80, s);
        }
        else if (pick < aFill) {
            // 内部稀疏填充：体积均匀（pdf ∝ r²）
            kind = 2.0;
            float uu = h01(u + 6u);
            t = 1.0 - pow(1.0 - uu, 1.0 / 2.6);
            t = clamp(t, 0.0, 0.99);
            float th = h01(u + 7u) * TAU;
            float rO = ROut(t, tierAmt);
            float r  = rO * sqrt(h01(u + 8u)) * 0.92;
            pos = vec3(r * cos(th), t * H, r * sin(th));
            q = clamp(r / max(ROut(t, 0.0), 1e-3), 0.0, 1.2);
            bright = 0.38;
        }
        else if (pick < aGnd) {
            // 地面光池：很淡的一圈，高斯径向
            kind = 4.0;
            t = 0.0;
            float th = h01(u + 7u) * TAU;
            float r  = R * (0.25 + 0.75 * sqrt(-2.0 * log(max(h01(u + 8u), 1e-6))) * 0.62);
            pos = vec3(r * cos(th), abs(gauss2(u + 9u).x) * 0.015, r * sin(th));
            q = 1.0;
            bright = 0.22 * exp(-r * r / (R * R * 1.4));
        }
        else {
            // 剩下的也放在外轮廓上（比例之和 < 1 时）
            kind = 1.0;
            t = clamp(1.0 - pow(1.0 - h01(u + 6u), 1.0 / 1.75), 0.0, 0.995);
            float th = h01(u + 7u) * TAU;
            float r  = ROut(t, tierAmt) * (1.0 - 0.04 * h01(u + 8u));
            pos = vec3(r * cos(th), t * H, r * sin(th));
            q = 1.0;
            bright = 0.62;
        }

        // 闪烁点：约 3%，从螺旋臂 / 外轮廓里挑
        if (kind < 1.5 && h01(u + 12u) < uLook.z) {
            kind = 3.0;
            size *= 1.7;
        }
    }
    else if (fid < nBody + nRib) {
        // ---------------- 光带：2 条，反向缠绕，更亮更连贯 ----------------
        kind = 5.0;
        float j    = fid - nBody;
        float per  = max(floor(nRib * 0.5), 1.0);
        float band = floor(j / per);
        band = min(band, 1.0);
        float k    = j - band * per;
        // 沿弧长分层采样，保证点距均匀、线条连贯
        float uu = clamp((k + h01(u + 6u)) / per, 0.0, 1.0);
        t = mix(uu, 1.0 - pow(1.0 - uu, 1.0 / 2.1), 0.85);
        t = clamp(t * 0.90 + 0.06, 0.0, 0.985);
        float th = -uShape2.x * t * TAU + band * 3.14159265 + 0.6;
        float rO = ROut(t, 0.0);
        float sig = 0.0045 * jit;
        vec2  g   = gauss2(u + 9u);
        float r   = rO * 0.99 + 0.008 + g.x * sig;
        th += g.y * sig / max(r, 0.05);
        pos = vec3(r * cos(th), t * H + gauss2(u + 10u).x * sig, r * sin(th));
        q = 2.0 + band + uu * 0.999;            // 光带：z = 2 + 光带编号 + 沿弧长位置（流光用）
        bright = uLook.y;
        size *= 0.9;
    }
    else if (fid < nBody + nRib + nStar) {
        // ---------------- 顶星：一个点，材质里画成六芒冰晶 ----------------
        P[id]          = vec3(0.0, H + 0.03, 0.0);
        Color[id]      = vec4(1.0);
        PointScale[id] = 1.0;
        Treeinfo[id]   = vec4(1.0, 6.0, 0.0, rnd);
        return;
    }
    else if (fid < nBody + nRib + nStar + nSnow) {
        // ---------------- 雪：家的位置（材质里按时间下落、横向飘动、景深）----------------
        vec3 lo = vec3(-9.0, -2.5, -9.0), hi = vec3(9.0, 7.0, 5.0);
        vec3 home = mix(lo, hi, vec3(h01(u + 30u), h01(u + 31u), h01(u + 32u)));
        float speed = mix(0.10, 0.28, h01(u + 33u));
        float sway  = mix(0.10, 0.45, h01(u + 34u));
        P[id]          = home;
        Color[id]      = vec4(SILVER * max(uExtra.z, 0.0), 1.0);
        PointScale[id] = 0.6 + 1.0 * pow(h01(u + 35u), 2.0);
        Treeinfo[id]   = vec4(speed, 7.0, sway, rnd);
        return;
    }
    else {
        // 多余的线程（不应该出现）：藏起来
        P[id] = vec3(0.0, -1000.0, 0.0);
        Color[id] = vec4(0.0);
        PointScale[id] = 0.0;
        Treeinfo[id] = vec4(0.0, -1.0, 0.0, 0.0);
        return;
    }

    // ---------------- 颜色：越外、越上越亮越白；越内、越下越冰蓝越暗 ----------------
    float qq = clamp(q, 0.0, 1.0);
    float w  = clamp(-0.15 + 0.55 * qq + 0.40 * t + (h01(u + 13u) - 0.5) * 0.35, 0.0, 1.0);
    vec3  deep = ICE * vec3(0.62, 0.80, 1.0);              // 内部 / 底部：更深的冰蓝
    vec3  col  = mix(deep, ICE, smoothstep(0.0, 0.5, w));
    col = mix(col, SILVER, smoothstep(0.45, 1.0, w));
    if (h01(u + 14u) < uLook.w)
        col = mix(col, CYAN, 0.75);

    float lum = mix(0.30, 1.0, qq) * mix(0.65, 1.2, t);
    if (kind == 5.0) { col = mix(SILVER, vec3(1.0), 0.35); lum = 1.0; }
    if (kind == 3.0) { col = vec3(1.0); lum = 1.0; bright = 2.6; }
    if (kind == 4.0) { col = ICE; lum = 1.0; }

    // 点数变化时整体亮度大致不变
    float dens = pow(300000.0 / nBody, 0.75);
    float b = uLook.x * bright * lum * (kind == 5.0 ? 1.0 : dens);
    b *= 0.75 + 0.5 * h01(u + 15u);

    P[id]          = pos;
    Color[id]      = vec4(col * b, 1.0);
    PointScale[id] = size;
    Treeinfo[id]   = vec4(t, kind, q, rnd);
}
