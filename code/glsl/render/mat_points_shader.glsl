// =====================================================================
// xmas · mat_points —— 所有点的材质（加法混合，HDR）
// ---------------------------------------------------------------------
// 普通粒子（kind 0–5）：柔边高斯点精灵
//   位置（聚散运动）在这里每帧算：POP 数据保持静态（树上位置 P + 星云位置 Pscatter），
//   每帧只更新 uniform → 渲染端不用每帧接收新的 36 万点数据（省 CPU）。
//   两套到位节奏按方向 dir（0 散 / 1 聚，已平滑）混合：
//     散开：delay = t·(1 − wS) + 随机，local = smoothstep(delay, delay + wS, g)
//     聚拢：delay = t·D + 随机（底部 0，顶部 D≈0.5），窗口 1 − D → 顶部在 g = 1 时刚好到位
//     聚拢时再加整体反应：c = C·smoothstep(0, 0.2, g)，所有星尘立刻往树轴收一小段
//   路径：p = Ry(S·(1 − local)) · mix(Ry(−S)·星尘位置, 树上位置, local)，飞行中叠加湍流
//   像素尺寸 = Pointsize × PointScale × 参考深度 / 深度；小于最小尺寸时钳住并按面积降亮度
//   星尘状态（local → 0）稍亮；光带散开后变暗；星云按云密度 Sdens 提对比
//   闪烁点（kind 3）：每点周期 2–6 秒的慢速 twinkle
//   光带（kind 5）：一道亮光沿螺旋往上走，周期约 4.5 秒，两条错开半个周期
// 顶星（kind 6）：一个大点精灵，像素着色器画六芒冰晶（纯白核心 + 带小分叉的六条细芒 + 冰蓝光晕）
//   亮度曲线：到位后停 0.3 秒 → 脉冲（0.12 秒升到峰值，再衰减）→ 4 秒周期呼吸；离开时快速淡出
// 雪（kind 7）：顶点着色器里按时间下落 + 横向飘动；离焦平面越远光斑越大越淡（总能量不变）
//
// Uniforms（Vectors 页）：
//   uSize  x = Pointsize(px)  y = 参考深度（焦平面）  z = 最小像素  w = 最大像素
//   uLook  x = 整体亮度  y = 精灵尾巴倍数  z = 背面亮度  w = 前后过渡的深度范围
//   uScat  x = 星尘亮度增益  y = 星尘尺寸增益  z = 散开时光带亮度  w = 近处淡出距离
//   uTime  x = 时间（秒）  y = Twinkle  z = 流光周期（秒）  w = 流光强度
//   uStar  x = 到位以来的秒数（离开后保持）  y = 离开以来的秒数  z = 是否到位（0/1）  w 未用
//          （来自 motion/null_star：Speed CHOP 在到位 / 离开的瞬间各自归零再累加，不跑 Python）
//   uStar2 x = 星芒长度（参考深度下的像素）  y = 亮度倍数  z = 脉冲峰值  w = 星芒转角
//   uSnow  x = 显示比例（Snowamount × 0.5）  y = 景深光斑系数（px）  z = 亮度倍数  w = 最大像素
//   uNeb   x = 星云对比量  y = 暗带亮度  z = 云团亮度  w 未用
//   uCam   x = 相机绕树轴摆动幅度（度）  y = 第二层摆动（度）  z = 上下浮动
//          w = 手的水平位置带动的环绕偏移（度，hand/null_hand 的 orbit，已平滑，±Orbitmax）
//          （相机本身不动，在这里让场景反向微转，省掉相机每帧的表达式求值）
//   uGather  x = g（平滑后的 Gather）  y = 散开窗口 wS  z = 散开延迟随机量  w = 螺旋角 S（弧度）
//   uGather2 x = 方向 dir（0 散 / 1 聚，平滑）  y = 聚拢时顶部延迟 D  z = 聚拢延迟随机量  w = 整体收缩量 C
//   uFlow    x 未用（时间用 uTime.x）  y = 漂移幅度  z = 漂移频率  w = 飞行湍流幅度
//   uSpin    x = 星云摆动幅度（弧度）  y = 树的转角（弧度）  z = 星云摆动角频率  w = 调试：> 0.5 跳过漂移噪声
// Attributes 页：PointScale  Treeinfo(float4)  Sdens  Pscatter(float3)
// 安全：尺寸 / 深度都有下限、上限；非有限的位置或颜色 → 丢到裁剪范围外。
// =====================================================================

#ifdef TD_VERTEX_SHADER

uniform vec4 uSize;
uniform vec4 uLook;
uniform vec4 uScat;
uniform vec4 uTime;
uniform vec4 uStar;
uniform vec4 uStar2;
uniform vec4 uSnow;
uniform vec4 uNeb;
uniform vec4 uCam;
uniform vec4 uGather;
uniform vec4 uGather2;
uniform vec4 uFlow;
uniform vec4 uSpin;

out Vert {
    vec3  color;
    float quad;        // 方片像素尺寸
    float sigma;       // 高斯 σ（像素）
    float bokeh;       // 0 = 高斯点，1 = 景深光斑（雪）
    flat float kind;
    float starPulse;
} oVert;

const float TAU = 6.28318530718;

float Hash(float x) { return fract(sin(x * 127.1 + 311.7) * 43758.5453); }

// 相机漂移：相机不动，整个场景绕树轴反向微转 + 上下浮动（视觉上等于相机绕树轴缓慢摆动）
vec3 CamDrift(vec3 p, float t)
{
    float deg = uCam.x * sin(t * 0.037) + uCam.y * sin(t * 0.083 + 1.3) + uCam.w;   // w = 手带动的环绕偏移
    float a   = -radians(deg);
    float c = cos(a), s = sin(a);
    p.xz = vec2(c * p.x - s * p.z, s * p.x + c * p.z);
    p.y -= uCam.z * sin(t * 0.051 + 0.7);
    return p;
}

vec3 RotY(vec3 p, float a)
{
    float c = cos(a), s = sin(a);
    return vec3(c * p.x - s * p.z, p.y, s * p.x + c * p.z);
}

// 随时间变化的 curl：两个 4D 噪声场梯度的叉乘（只取空间分量）
vec3 Curl4(vec3 p, float t)
{
    vec3 g1 = TDSimplexNoiseDeriv(vec4(p, t)).xyz;
    vec3 g2 = TDSimplexNoiseDeriv(vec4(p + vec3(31.4, 47.2, 12.9), t + 19.7)).xyz;
    return cross(g1, g2);
}

// 聚散运动：T = 树上位置，H = 星云里的家；返回当前位置，local = 本点聚合度
vec3 Motion(vec3 T, vec3 H, float tt, float rnd, float time, out float local)
{
    float g   = clamp(uGather.x, 0.0, 1.0);
    float dir = clamp(uGather2.x, 0.0, 1.0);
    tt = clamp(tt, 0.0, 1.0);
    float wS     = clamp(uGather.y, 0.05, 1.0);
    float dS     = clamp(tt * (1.0 - wS) + (rnd - 0.5) * uGather.z, 0.0, 1.0 - wS);
    float localS = smoothstep(dS, dS + wS, g);
    float D      = clamp(uGather2.y, 0.0, 0.9);
    float dG     = clamp(tt * D + (rnd - 0.5) * uGather2.z, 0.0, D);
    float localG = smoothstep(dG, dG + 1.0 - D, g);
    local = mix(localS, localG, dir);

    vec3 treeP = RotY(T, uSpin.y);                      // 整树自转
    if (local >= 0.9999)
        return treeP;                                   // 到位：安静，不算噪声

    vec3 home  = RotY(H, sin(time * uSpin.z) * uSpin.x);   // 整片星云极慢地来回摆
    vec3 drift = vec3(0.0);
    if (uSpin.w < 0.5) {
        drift = Curl4(home * max(uFlow.z, 0.01), time * 0.035);
        drift = drift / (1.0 + 0.35 * length(drift)) * uFlow.y;
    }
    vec3 dust = home + drift;
    float c = uGather2.w * smoothstep(0.0, 0.2, g) * dir;   // 聚拢时的整体反应
    dust.xz *= 1.0 - c;
    dust.y   = mix(dust.y, 2.0, c * 0.6);
    dust     = RotY(dust, -1.2 * c);

    float S = uGather.w;
    vec3 p = RotY(mix(RotY(dust, -S), treeP, local), S * (1.0 - local));
    float fly = local * (1.0 - local) * 4.0;
    if (fly > 0.001) {
        vec3 turb = Curl4(p * 0.9 + 5.3, time * 0.11 + rnd * 3.0);
        p += turb / (1.0 + 0.35 * length(turb)) * uFlow.w * fly;
    }
    if (any(isnan(p)) || any(isinf(p)))
        p = treeP;
    return p;
}

// 顶星亮度：tau = 当前时间 − 到位时刻 − 0.3
float StarCurve(float tau, out float pulse)
{
    if (tau < 0.0) { pulse = 0.0; return 0.0; }
    pulse = (tau < 0.12) ? smoothstep(0.0, 0.12, tau) : exp(-(tau - 0.12) / 0.28);
    float breath = 0.82 + 0.18 * cos(TAU * (tau - 0.7) / 4.0);      // 4 秒周期
    float base   = smoothstep(0.05, 0.7, tau) * breath;
    return base + max(uStar2.z, 0.0) * pulse;
}

void Hide()
{
    oVert.color = vec3(0.0);
    oVert.quad = 1.0;
    oVert.sigma = 1.0;
    oVert.bokeh = 0.0;
    oVert.starPulse = 0.0;
    gl_PointSize = 1.0;
    gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
}

void main()
{
    vec4  col   = TDPointColor();
    float ps    = TDAttrib_PointScale();
    vec4  info  = TDAttrib_Treeinfo();
    float sdens = clamp(TDAttrib_Sdens(), 0.0, 1.0);
    float kind  = info.y;
    float rnd   = info.w;
    float time  = uTime.x;
    oVert.kind  = kind;
    oVert.bokeh = 0.0;
    oVert.starPulse = 0.0;

    vec3  pos   = TDPos();
    float local = 1.0;
    if (kind < 5.5)                                     // 树上的点：聚散运动；顶星 / 雪不参与
        pos = Motion(pos, TDAttrib_Pscatter(), info.x, rnd, time, local);
    float scat  = 1.0 - local;

    // ---------------- 雪：下落 + 横飘（位置在这里算）----------------
    if (kind > 6.5) {
        if (rnd >= clamp(uSnow.x, 0.0, 1.0)) { Hide(); return; }
        float speed = info.x, sway = info.z;
        float h1 = Hash(rnd * 91.7), h2 = Hash(rnd * 53.3);
        const float TOP = 7.0, SPAN = 9.5, XW = 18.0;
        pos.y = TOP - mod((TOP - pos.y) + speed * time, SPAN);
        pos.x += sway * sin(time * (0.18 + 0.30 * h1) + rnd * 50.0) + 0.03 * time;
        pos.x  = -9.0 + mod(pos.x + 9.0, XW);
        pos.z += 0.5 * sway * cos(time * (0.15 + 0.25 * h2) + rnd * 80.0);
    }

    vec4 worldPos = TDDeform(pos);
    worldPos.xyz  = CamDrift(worldPos.xyz, time);
    vec4 clip     = TDWorldToProj(worldPos);
    int  ci       = TDCameraIndex();
    vec3 camPos   = uTDMats[ci].camInverse[3].xyz;
    float depth   = max(length(worldPos.xyz - camPos), 0.05);
    float focus   = max(uSize.y, 0.1);

    // ---------------- 顶星 ----------------
    if (kind > 5.5 && kind < 6.5) {
        // uStar.x = 到位以来的秒数（离开后保持不变）  y = 离开以来的秒数  z = 现在是否到位
        float tau = uStar.x - 0.3;
        float pulse;
        float I = StarCurve(tau, pulse);
        if (uStar.z < 0.5) {
            float f = exp(-max(uStar.y, 0.0) / 0.12);     // 散开时顶星先灭
            I *= f; pulse *= f;
        }
        I *= max(uStar2.y, 0.0);
        if (I < 0.0005 || any(isnan(clip))) { Hide(); return; }
        float L = max(uStar2.x, 4.0) * focus / depth * (1.0 + 0.35 * pulse);
        float quad = clamp(ceil(2.2 * L) + 2.0, 8.0, 384.0);
        oVert.quad = quad;
        oVert.sigma = 1.0;
        oVert.color = vec3(I);
        oVert.starPulse = pulse;
        gl_PointSize = quad;
        gl_Position = clip;
        return;
    }

    // ---------------- 普通粒子 / 雪 ----------------
    float gain = mix(1.0, max(uScat.x, 0.0), scat);
    if (kind > 4.5 && kind < 5.5)
        gain *= mix(1.0, clamp(uScat.z, 0.0, 1.0), scat);
    // 星云疏密：云团亮、暗带暗（只在星尘状态）
    gain *= mix(1.0, mix(uNeb.y, uNeb.z, sdens), scat * clamp(uNeb.x, 0.0, 1.0));
    ps *= mix(1.0, max(uScat.y, 0.1), scat);

    // 闪烁点：每点周期 2–6 秒，慢速随机
    if (kind > 2.5 && kind < 3.5) {
        float per = mix(2.0, 6.0, Hash(rnd * 7.13));
        float s   = 0.5 + 0.5 * sin(TAU * time / per + rnd * 37.0);
        float tw  = s * s * s;
        float a   = clamp(uTime.y, 0.0, 2.0);
        gain *= max(1.0 + a * (1.8 * tw - 0.45), 0.0);
    }

    // 光带流光：亮头 + 往下拖的尾巴，沿弧长往上走
    if (kind > 4.5 && kind < 5.5) {
        float band = floor(info.z - 2.0 + 1e-3);
        float u    = fract(info.z);
        float per  = max(uTime.z, 0.5);
        float ph   = fract((time + band * per * 0.5) / per);
        float head = ph * 1.25 - 0.1;
        float d    = head - u;
        float glow = (d >= 0.0) ? exp(-d / 0.03) : exp(-(d * d) / (0.008 * 0.008));
        gain *= 1.0 + max(uTime.w, 0.0) * glow * local;
        col.rgb = mix(col.rgb, vec3(1.0), clamp(glow * local, 0.0, 1.0) * 0.5);
    }

    float minPx = max(uSize.z, 0.5);
    float maxPx = max(uSize.w, minPx);
    float px    = max(uSize.x, 0.0) * max(ps, 0.0) * focus / depth;
    float energy = 1.0;
    float nearFade;

    if (kind > 6.5) {
        // 雪：景深光斑。离焦越远越大，总能量不变 → 越大越淡
        float coc  = max(uSnow.y, 0.0) * abs(depth - focus) / depth;
        float base = max(px * 0.9, minPx);
        float size = min(sqrt(base * base + coc * coc), max(uSnow.w, base));
        energy = (base * base) / (size * size);
        px = size;
        oVert.bokeh = clamp(coc / max(size, 1e-3), 0.0, 1.0);
        nearFade = smoothstep(0.6, 1.5, depth);
        gain *= max(uSnow.z, 0.0);
    } else {
        if (px < minPx) {
            energy = (px * px) / (minPx * minPx);
            px = minPx;
        }
        px = min(px, maxPx);
        float nearD = max(uScat.w, 0.2);
        nearFade = smoothstep(nearD * 0.4, nearD, depth);
    }

    float tail  = clamp(uLook.y, 1.0, 4.0);
    float quad  = clamp(ceil(px * tail) + 1.0, 2.0, 128.0);
    oVert.quad  = quad;
    oVert.sigma = max(px / 2.3548, 0.25);

    // 体积感：比树轴远的点（树的背面）变暗
    float range = max(uLook.w, 0.1);
    float back  = smoothstep(-range, range, depth - focus);
    float vol   = (kind > 6.5) ? 1.0 : mix(1.1, clamp(uLook.z, 0.0, 1.0), back);
    oVert.color = col.rgb * gain * energy * vol * nearFade * max(uLook.x, 0.0);

    if (ps <= 0.0 || any(isnan(clip)) || any(isinf(clip))
        || any(isnan(oVert.color)) || any(isinf(oVert.color))) {
        Hide();
        return;
    }
    gl_PointSize = quad;
    gl_Position  = clip;
}

#endif

#ifdef TD_PIXEL_SHADER

uniform vec4 uStar2;

in Vert {
    vec3  color;
    float quad;
    float sigma;
    float bokeh;
    flat float kind;
    float starPulse;
} iVert;

layout(location = 0) out vec4 oFragColor[TD_NUM_COLOR_BUFFERS];

const vec3 ICE = vec3(0.561, 0.827, 1.000);

// 一条星芒上的小分叉：在 along = s 处，往外 ±60° 伸出长 len 的细枝
float Barb(float along, float perp, float s, float len, float w)
{
    float x = along - s;
    float y = perp;
    float a = x * 0.5 + y * 0.866;            // 沿分叉方向
    float d = abs(x * 0.866 - y * 0.5);       // 离分叉的距离
    if (a < 0.0 || a > len) return 0.0;
    return exp(-(d * d) / (w * w)) * (1.0 - a / len);
}

vec3 Star(vec2 v, float pulse)
{
    // v：以星芒长度为 1 的坐标
    float r  = length(v);
    float an = atan(v.y, v.x) - 1.5707963 - uStar2.w;   // 一条芒朝上
    float seg = 1.0471976;                              // 60°
    float fa = mod(an + seg * 0.5, seg) - seg * 0.5;
    float along = r * cos(fa);
    float perp  = r * abs(sin(fa));

    float w   = mix(0.016, 0.006, clamp(along, 0.0, 1.0));
    float arm = exp(-(perp * perp) / (w * w)) * pow(clamp(1.0 - along, 0.0, 1.0), 1.5);
    float barbs = Barb(along, perp, 0.34, 0.16, 0.008) + 0.8 * Barb(along, perp, 0.58, 0.10, 0.007);
    barbs *= step(0.0, along);

    float core = exp(-(r * r) / (2.0 * 0.035 * 0.035));
    float glow = exp(-(r * r) / (2.0 * 0.12 * 0.12));
    float halo = exp(-(r * r) / (2.0 * 0.38 * 0.38));

    vec3 c = vec3(1.0) * (core * 3.0 + arm * 1.3 + barbs * 0.9)
           + mix(vec3(1.0), ICE, 0.5) * glow * (0.55 + 0.8 * pulse)
           + ICE * halo * (0.22 + 0.25 * pulse);
    return c;
}

void main()
{
    TDCheckDiscard();
    vec2  pc   = (TDPointCoord() - 0.5) * iVert.quad;     // 像素坐标，中心为 0
    float edge = 0.5 * iVert.quad;

    if (iVert.kind > 5.5 && iVert.kind < 6.5) {
        float L = max(edge / 1.1, 1.0);
        vec3 c = Star(pc / L, iVert.starPulse) * iVert.color;
        c *= 1.0 - smoothstep(0.9, 1.0, length(pc) / edge);
        oFragColor[0] = TDOutputSwizzle(vec4(c, 0.0));
        return;
    }

    float d  = length(pc);
    float s  = iVert.sigma;
    float a  = exp(-(d * d) / (2.0 * s * s));
    if (iVert.bokeh > 0.0) {
        // 景深光斑：边缘稍亮、柔和的圆盘
        float rr   = max(edge - 1.0, 1.0);
        float disc = (1.0 - smoothstep(rr * 0.82, rr, d)) * (0.8 + 0.2 * smoothstep(0.3, 0.9, d / rr));
        a = mix(a, disc * 0.55, iVert.bokeh);
    }
    a *= 1.0 - smoothstep(edge * 0.8, edge, d);           // 方片边缘归零，不出方块
    oFragColor[0] = TDOutputSwizzle(vec4(iVert.color * a, 0.0));
}

#endif
