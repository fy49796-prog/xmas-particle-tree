// =====================================================================
// xmas · scatter —— 散开形态（目标 B）：铺满画面、有纵深的扁椭球星云
// ---------------------------------------------------------------------
// 每个点一个散开位置 Pscatter 和所在处的云密度 Sdens（静态，参数不变就不重算）：
//   1) 在扁椭球里取候选点，按 fbm 密度做拒绝采样（最多 8 次）→ 星云的疏密
//   2) 沿 curl noise 流场积分若干步 → 扭出丝状 / 漩涡结构
// curl：v = ∇n1 × ∇n2（两个噪声场梯度的叉乘，散度为零）
// TDSimplexNoiseDeriv(vec3) 返回 (dx, dy, dz, 噪声值)
//
// Uniforms（Vectors 页，自动声明）：
//   uCenter  xyz = 星云中心  w = 种子
//   uRadius  xyz = 椭球半径  w = z 上限（离相机太近的点推回去）
//   uFlow    x = 噪声频率  y = 积分步长  z = 步数（≤ 24）  w = 密度对比度
// 安全：循环次数固定上限；除法有下限。
// =====================================================================

const float TAU = 6.28318530718;

uint pcg(uint v)
{
    uint s = v * 747796405u + 2891336453u;
    uint w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u;
    return (w >> 22u) ^ w;
}
float h01(uint v) { return float(pcg(v)) * (1.0 / 4294967295.0); }

vec3 gauss3(uint s)
{
    float u1 = max(h01(s), 1e-7), u2 = h01(s + 1u);
    float u3 = max(h01(s + 2u), 1e-7), u4 = h01(s + 3u);
    float r1 = sqrt(-2.0 * log(u1)), r2 = sqrt(-2.0 * log(u3));
    return vec3(r1 * cos(TAU * u2), r1 * sin(TAU * u2), r2 * cos(TAU * u4));
}

// 单位球内均匀分布
vec3 InBall(uint s)
{
    vec3 d = normalize(gauss3(s) + vec3(1e-6));
    return d * pow(h01(s + 7u), 1.0 / 3.0);
}

float Fbm(vec3 p)
{
    float n = TDSimplexNoise(p) * 0.6;
    n += TDSimplexNoise(p * 2.03 + 17.1) * 0.28;
    n += TDSimplexNoise(p * 4.11 + 41.7) * 0.12;
    return n;                       // 约 -1..1
}

vec3 Curl(vec3 p)
{
    vec3 g1 = TDSimplexNoiseDeriv(p).xyz;
    vec3 g2 = TDSimplexNoiseDeriv(p + vec3(31.4, 47.2, 12.9)).xyz;
    return cross(g1, g2);
}

void main()
{
    const uint id = TDIndex();
    if (id >= TDNumElements())
        return;

    vec3  C    = uCenter.xyz;
    vec3  Rad  = max(uRadius.xyz, vec3(0.1));
    float freq = max(uFlow.x, 0.01);
    uint  u    = id * 32u + uint(uCenter.w) * 104729u + 0xC0FFEEu;

    // ---- 1) 拒绝采样：密度 = fbm 的形状 × 很弱的向心衰减 ----
    //      最多 16 次；接受概率 = 密度^对比度 → 云团更聚、暗带更空
    //      全部被拒时取试过的密度最高的那个（不落回均匀分布，暗带才干净）
    vec3  p = C + InBall(u) * Rad;
    float bestD = -1.0;
    vec3  bestP = p;
    float accD  = 0.0;
    bool  ok    = false;
    for (int k = 0; k < 16; k++) {
        vec3 c = C + InBall(u + uint(k) * 11u + 3u) * Rad;
        vec3 q = (c - C) / Rad;
        float raw  = smoothstep(-0.15, 0.55, Fbm(c * freq * 0.7));
        float dens = pow(raw, max(uFlow.w, 0.1)) * mix(1.0, 0.6, dot(q, q));
        if (dens > bestD) { bestD = dens; bestP = c; }
        if (h01(u + 200u + uint(k)) < dens) {
            p = c; accD = raw; ok = true;
            break;
        }
    }
    if (!ok) {
        p = bestP;
        accD = pow(max(bestD, 0.0), 1.0 / max(uFlow.w, 0.1));
    }

    // ---- 2) 沿 curl 流场积分，扭出丝状结构 ----
    int   steps = clamp(int(uFlow.z + 0.5), 0, 24);
    float h     = uFlow.y;
    for (int k = 0; k < 24; k++) {
        if (k >= steps) break;
        vec3 v = Curl(p * freq);
        p += v / (1.0 + length(v)) * h;
    }

    // 跑出椭球的点散回内部靠外的一层（不贴在表面上，避免堆出亮边），并离相机远一点
    vec3 q = (p - C) / Rad;
    float r = length(q);
    if (r > 1.0)
        p = C + (q / max(r, 1e-4)) * mix(0.55, 0.98, h01(u + 301u)) * Rad;
    p.z = min(p.z, uRadius.w - 0.4 * h01(u + 300u));

    Pscatter[id] = p;
    Sdens[id]    = clamp(accD, 0.0, 1.0);    // 所在处的云密度（材质里让云团亮、暗带暗）
}
