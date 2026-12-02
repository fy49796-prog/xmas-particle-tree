// =====================================================================
// xmas · glsl_final —— 最终合成（HDR 进，显示值出）
// ---------------------------------------------------------------------
// 输入：0 = 粒子渲染（HDR，加法）  1 = 紧 bloom（只有 bloom 本身）
//       宽 bloom 由紧 bloom 的 mipmap 三级混合得到（输入过滤设为 mipmap）
// 顺序：背景（深夜蓝 + 中心微弱提亮 + 很淡的雾）+ 粒子 + bloom
//       → 边缘轻微色差 → 曝光 → 色调映射（亮部自然变银白）→ 冷调调色
//       → 暗角 → 很淡的胶片颗粒
// Uniforms（Vectors 页）：
//   uMix   x = 曝光  y = 紧 bloom 量  z = 宽 bloom 量  w = 时间（帧，用于颗粒 / 雾漂移）
//   uBgA   rgb = 背景暗部 #04070D   a = 背景中心提亮半径
//   uBgB   rgb = 背景中心 #0A1424   a = 雾强度
//   uFx    x = 色差强度  y = 颗粒强度  z = 暗角强度  w = 暗部抬升（不压死）
//   uGrade x = 饱和度  y = 色调映射白点  z = 冷调强度  w = 背景中心高度 (0..1, 从下往上)
//   uGrade2 x = 粒子 S 曲线（通透感）  y = 暗部颗粒比例  z = 宽光晕起始 mip 级（随 Bloomradius）  w 未用
// 背景只在这里算（不另开一张图）；所有采样坐标 clamp，除法有下限。
// =====================================================================

uniform vec4 uMix;
uniform vec4 uBgA;
uniform vec4 uBgB;
uniform vec4 uFx;
uniform vec4 uGrade;
uniform vec4 uGrade2;

layout(location = 0) out vec4 fragColor;

float hash12(vec2 p)
{
    vec3 p3 = fract(vec3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

vec3 Scene(vec2 uv)
{
    uv = clamp(uv, vec2(0.0), vec2(1.0));
    vec3 c = textureLod(sTD2DInputs[0], uv, 0.0).rgb;
    vec3 tight = textureLod(sTD2DInputs[1], uv, 0.0).rgb;
    // 宽光晕：从紧 bloom 的 mipmap 取三级再混合（不再单开一个 Bloom TOP，省 CPU）
    float L = clamp(uGrade2.z, 0.0, 9.0);
    vec3 wide = textureLod(sTD2DInputs[1], uv, L).rgb * 0.45
              + textureLod(sTD2DInputs[1], uv, L + 1.5).rgb * 0.35
              + textureLod(sTD2DInputs[1], uv, L + 3.0).rgb * 0.30;
    c += tight * uMix.y + wide * uMix.z;
    return max(c, vec3(0.0));
}

void main()
{
    vec2 uv  = vUV.st;
    vec2 res = uTDOutputInfo.res.zw;
    float aspect = res.x / max(res.y, 1.0);
    vec2 p = (uv - vec2(0.5, uGrade.w)) * vec2(aspect, 1.0);    // 以树为中心
    vec2 q = (uv - 0.5) * vec2(aspect, 1.0);                     // 以画面为中心
    float t = uMix.w / 60.0;

    // ---- 背景：深夜蓝，中心很弱的径向提亮 + 很淡的雾 ----
    float rad = max(uBgA.a, 0.05);
    float glow = exp(-dot(p, p) / (rad * rad));
    vec3 bg = mix(uBgA.rgb, uBgB.rgb, glow);
    float fogN = TDSimplexNoise(vec3(uv * vec2(aspect, 1.0) * 1.6, t * 0.015)) * 0.5 + 0.5;
    fogN *= TDSimplexNoise(vec3(uv * vec2(aspect, 1.0) * 3.7 + 7.3, t * 0.02)) * 0.25 + 0.75;
    float fogH = mix(1.0, 0.35, smoothstep(0.0, 0.8, uv.y));      // 靠下的雾稍浓
    bg += uBgB.rgb * uBgB.a * fogN * fogH;

    // ---- 粒子 + bloom，边缘轻微色差（越靠边越明显）----
    vec2 dir = uv - 0.5;
    float r2 = dot(q, q);
    vec2 ca = dir * uFx.x * r2 * 0.012;
    vec3 sc;
    sc.r = Scene(uv + ca).r;
    sc.g = Scene(uv).g;
    sc.b = Scene(uv - ca).b;

    vec3 hdr = sc * max(uMix.x, 0.0);

    // ---- 色调映射：逐通道指数，亮部自然趋向银白 ----
    float wp = max(uGrade.y, 0.1);
    vec3 col = (1.0 - exp(-hdr * wp)) / (1.0 - exp(-wp));
    col = clamp(col, 0.0, 1.0);

    // ---- 冷调调色（只作用于粒子）：饱和度、通透感（轻微 S 曲线）、暗部偏冷 ----
    float lum = dot(col, vec3(0.2126, 0.7152, 0.0722));
    col = clamp(mix(vec3(lum), col, uGrade.x), 0.0, 1.0);
    col = mix(col, col * col * (3.0 - 2.0 * col), clamp(uGrade2.x, 0.0, 1.0));
    vec3 coolTint = vec3(0.93, 0.98, 1.06);
    col *= mix(vec3(1.0), coolTint, uGrade.z * (1.0 - lum));

    // 背景在调色之后用滤色叠上去，保持设定的颜色值；暗部再抬一点点（不压死）
    col = 1.0 - (1.0 - col) * (1.0 - clamp(bg, 0.0, 1.0));
    col = col + uFx.w * vec3(0.55, 0.75, 1.0) * (1.0 - col);
    lum = dot(col, vec3(0.2126, 0.7152, 0.0722));

    // ---- 暗角 ----
    float vig = 1.0 - uFx.z * smoothstep(0.35, 1.25, length(q * vec2(0.9, 1.15)));
    col *= vig;

    // ---- 胶片颗粒（中间调最明显，亮部 / 纯黑处弱）----
    float g = hash12(uv * res + fract(t * 17.31) * 517.0) - 0.5;
    g += hash12(uv * res * 0.5 + fract(t * 9.17) * 311.0) - 0.5;
    // 暗部（背景）里的颗粒压到 uGrade2.y 倍，避免把夜空蒙成灰色
    float gDark = mix(clamp(uGrade2.y, 0.0, 1.0), 1.0, smoothstep(0.03, 0.25, lum));
    col += g * uFx.y * gDark * (0.35 + 0.65 * (1.0 - abs(lum * 2.0 - 1.0)));

    col = clamp(col, 0.0, 1.0);
    fragColor = TDOutputSwizzle(vec4(col, 1.0));
}
