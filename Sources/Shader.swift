/// 首次运行时编译，系统会缓存结果
let shader = """
#include <metal_stdlib>
using namespace metal;
struct Limb { float4x4 inv; float4 bend, wave, grow, box, ball; float slice, step, pad, fold; float4 thin; };
struct Scene { float4 place, light, badge; float eye, alpha, shadow, rim, thick, round, boss, pit, tile, body; int count, whole; };
struct Quad { float4 at [[position]]; float2 q; };
typedef texture2d<float> Tex;
typedef texture2d_array<float> Texs;
constexpr sampler S(filter::linear, mip_filter::linear, address::clamp_to_edge);

vertex Quad cover(uint i [[vertex_id]], constant Scene &s [[buffer(0)]], constant float2 &view [[buffer(2)]]) {
    float2 q = (float2(i & 1, i >> 1) * 2 - 1) * s.place.w;
    return { float4((s.place.xy + q * s.place.z) / view * 2 - 1, 0, 1), q };
}
static float2 uv(float2 p) { return float2(p.x + .5, .5 - p.y); }
/// x 是图形的轮廓，y 是填了洞的外轮廓
static float2 edges(Texs e, float2 p, float n) { float2 b = clamp(p, -.498, .498); return e.sample(S, uv(b), uint(n), level(0)).rg + length(p - b); }

/// 平面内的变形：反着推回零件原来的位置
static float2 warp(float2 p, constant Limb &k) {
    if (k.grow.y > 0) {     // 只拉长中段，端头的圆角不变形
        float h = k.grow.y, c = k.grow.w, u = p.y - k.grow.x, full = h + k.grow.z;
        if (u > full - c) p.y -= k.grow.z; else if (u > c) p.y = k.grow.x + c + (u - c) * (h - 2 * c) / max(full - 2 * c, .001);
    }
    if (k.wave.x != 0) {    // 离头越远摆得越开，尾梢拖在后面
        float u = clamp(dot(p - k.bend.xy, k.bend.zw) / k.wave.z, 0., 1.2);
        p -= float2(-k.bend.w, k.bend.z) * k.wave.x * u * u * sin(k.wave.y - k.wave.w * u);
    }
    return p;
}

/// 一束光碰到零件所在的平面。对折的零件有左右两片，j 是第几片
static bool meet(float3 o, float3 d, constant Limb &k, int j, thread float2 &l, thread float &t, thread float3 &n) {
    if (k.fold == 0) {
        if (j > 0 || abs(d.z) < .04) return false;
        t = -o.z / d.z; l = warp(o.xy + d.xy * t, k); n = float3(0, 0, 1); return t > 0;
    }
    float s = j ? -1 : 1, c = cos(k.fold), f = sin(k.fold), x = s * (o.x - k.bend.x), v = s * d.x, g = d.z * c - v * f;
    if (abs(g) < .04) return false;
    t = (x * f - o.z * c) / g; float a = x + v * t;
    l = float2(k.bend.x + s * a / c, o.y + d.y * t); n = float3(-s * f, 0, c);
    return t > 0 && a >= 0;
}

/// 上下各一条柔光灯，左右是暗的：正对着看时只照亮上下两道边，转身时从面上扫过去
static float lamps(float3 R) {
    return smoothstep(.28, .80, R.y) + .6 * smoothstep(.40, .92, -R.y) + .5 * smoothstep(.16, .0, abs(R.x - .52)) * smoothstep(-.2, .3, R.z) * smoothstep(-.7, .2, R.y);
}
/// 玻璃面上的反光：正对着几乎看不见，擦着边看才亮，带一点本色
static float3 shine(float3 N, float3 V, float3 c) { return (.05 + .95 * pow(1 - max(dot(N, V), .35), 4.)) * lamps(reflect(-V, N)) * 3 * mix(float3(1), c, .25); }
/// 亮边：贴着轮廓里侧的一道，朝上朝下的亮，朝左朝右的略暗。m 是离轮廓多近，g 是轮廓朝外的方向
static float3 trim(float m, float2 g, float3 c) { return c * (1 - .14 * m * (1 - abs(g.y))) + pow(m, 1.5) * (smoothstep(.1, .9, g.y) + .75 * smoothstep(.1, .9, -g.y)) * .42 * mix(float3(1), c, .45); }
/// 光从上面进来，聚在下半截。b 是相对零件中心的位置
static float pool(float3 b) { b.y += .75; return exp(-3.2 * dot(b, b)); }

/// 影子：从底面朝光走，看碰到的地方落在轮廓里还是外；离得越远越虚。光是穿过图形落下来的，影子带着它的颜色
static float4 cast(float3 P, float3 L, Texs ink, Texs e, constant Limb *k, constant Scene &s, bool solid) {
    float o = 0, sum = 1e-4; float3 c = 0;
    for (int i = 0; i < s.count; i++) for (int j = 0; j < 2; j++) {
        float3 q = k[i].ball.xyz - P; float far = dot(q, L) + k[i].ball.w;
        if (far < 0 || length(cross(q, L)) > k[i].ball.w + .01 + .5 * far) break;     // 虚边也够不着
        float2 l; float t; float3 n;
        if (!meet((k[i].inv * float4(P, 1)).xyz, (k[i].inv * float4(L, 0)).xyz, k[i], j, l, t, n)) continue;
        float2 d = edges(e, l, k[i].slice);
        float b = .008 + .5 * t, x = (1 - smoothstep(-b, b, solid ? d.y - s.rim : d.x)) * smoothstep(0., solid ? .18 : .01, t);     // 转身时有一半会穿到影子后面，渐渐收掉才没有硬边
        o = max(o, x); c += x * ink.sample(S, uv(clamp(l, -.45, .45)), uint(k[i].slice), level(3)).rgb; sum += x;
    }
    return float4(c / sum, o);
}

/// 影子的颜色：只留下色彩，不带白，不然浅色的图形在深色背景上会拖出一团雾
static float3 shade(float3 c, float k) { float g = min3(c.r, c.g, c.b); return (c - g) * k + g * .12; }

// ---- 图标里 ----
static float4 inlayAt(float2 q, constant Scene &s, constant Limb *k, Tex base, Texs ink, Texs e, float lod, float px) {
    float3 L = normalize(s.light.xyz); float4 o = 0; float2 rest = edges(e, q, s.tile);
    float inside = smoothstep(.003, -.006, rest.x);
    if (s.pit > 0) {        // 图形出去以后留下的凹槽
        float3 c = s.whole ? base.sample(S, uv(q), level(5)).rgb * .82 : base.sample(S, uv(q), level(0)).rgb;
        float hole = s.whole ? rest.x : rest.y, in_ = smoothstep(.006, -.006, hole), dark = smoothstep(.42, .16, dot(c, float3(.3, .6, .1)));
        float lip = smoothstep(-.016, .016, s.whole ? edges(e, q + L.xy * .03, s.tile).x : edges(e, q + L.xy * .03, s.tile).y);
        float3 sunk = mix(c * (.90 - .24 * lip), c + .075 - .06 * lip, dark);
        float ring = smoothstep(.016, .004, abs(hole - .004)) * smoothstep(.0, .03, (s.whole ? edges(e, q - L.xy * .03, s.tile).x : edges(e, q - L.xy * .03, s.tile).y) - hole);
        float a = s.whole ? inside : max(base.sample(S, uv(q), level(0)).a, in_) * inside;
        o = float4(mix(c, sunk, in_) + ring * .16 * (s.whole ? 0 : 1), 1) * a * s.pit;
    } else if (!s.whole) { o = base.sample(S, uv(q), level(lod)); o.rgb *= o.a; }
    if (s.count > 0) {
        float3 Ls = s.whole ? normalize(float3(-.12, .42, 1)) : normalize(float3(-.30, .62, 1));
        float4 sh = cast(float3(q, s.whole ? -.05 : 0), Ls, ink, e, k, s, false); sh.a *= (s.whole ? .34 : .36) * s.shadow * (s.whole ? 1 : inside);
        o = o * (1 - sh.a) + float4(s.whole ? float3(0) : shade(sh.rgb, .45), 1) * sh.a;
    }
    for (int i = 0; i < s.count; i++) for (int j = 0; j < 2; j++) {
        float2 l; float t; float3 flat_;
        if (!meet((k[i].inv * float4(0, 0, s.eye, 1)).xyz, (k[i].inv * float4(q, -s.eye, 0)).xyz, k[i], j, l, t, flat_) || any(abs(l) > .5)) continue;
        float4 c = ink.sample(S, uv(l), uint(k[i].slice), level(lod));
        if (c.a <= .002) continue;
        // 面是平的，只有边上一圈圆下去
        float h = .006, r = s.whole ? .040 : .030, n0 = k[i].slice;
        float2 g = float2(edges(e, l + float2(h, 0), n0).x - edges(e, l - float2(h, 0), n0).x, edges(e, l + float2(0, h), n0).x - edges(e, l - float2(0, h), n0).x) / (2 * h);
        float m = saturate(1 + edges(e, l, n0).x / r);
        float2 lean = g * m * m * 1.9 + l * .12;
        float3 n = normalize(float3(flat_.z * lean.x + flat_.x, lean.y, flat_.z - flat_.x * lean.x));
        float3 N = normalize(transpose(float3x3(k[i].inv[0].xyz, k[i].inv[1].xyz, k[i].inv[2].xyz)) * n), V = normalize(float3(-q, s.eye));
        if (dot(N, V) < 0) N = -N;
        float3 b = float3(q, 0) - k[i].ball.xyz; b.z = 0;
        float low = pool(b / k[i].ball.w); float3 lit = trim(saturate(1 + edges(e, l, n0).x / max(.011, px * 2.4)), g / max(1., length(g)), c.rgb * (.98 + .14 * low)) + shine(N, V, c.rgb);
        o = o * (1 - c.a) + float4(mix(c.rgb, lit, s.light.w), 1) * c.a;
    }
    if (s.badge.w > 0) o *= smoothstep(-.004, .012, length(max(abs(q - s.badge.xy) - float2(s.badge.z, 0), 0.)) - s.badge.w);
    return o * s.alpha;
}
fragment float4 inlay(Quad v [[stage_in]], constant Scene &s [[buffer(0)]], constant Limb *k [[buffer(1)]], Tex base [[texture(0)]], Texs ink [[texture(1)]], Texs e [[texture(2)]]) {
    // 图标在屏幕上只有几十个像素，每个像素取四处，斜边才顺
    float2 x = dfdx(v.q), y = dfdy(v.q); float px = length(x), lod = max(0., log2(px * ink.get_width()) - 1);
    return (inlayAt(v.q + x * .125 + y * .375, s, k, base, ink, e, lod, px) + inlayAt(v.q - x * .375 + y * .125, s, k, base, ink, e, lod, px)
          + inlayAt(v.q + x * .375 - y * .125, s, k, base, ink, e, lod, px) + inlayAt(v.q - x * .125 - y * .375, s, k, base, ink, e, lod, px)) / 4;
}

// ---- 站出来 ----
static float slab(float d, float z, float h, float r) { float2 w = float2(d + r, abs(z) - h + r); return min(max(w.x, w.y), 0.) + length(max(w, 0.)) - r; }
static float3 unfold(float3 l, constant Limb &k) {
    if (k.fold == 0) return l;
    float s = l.x < k.bend.x ? -1 : 1, a = abs(l.x - k.bend.x), c = cos(k.fold), f = sin(k.fold);
    return float3(k.bend.x + s * (a * c + l.z * f), l.y, l.z * c - a * f);
}
/// 底下一层是外轮廓加描边，图形比它高出一点
static float solid(float3 l, constant Limb &k, constant Scene &s, Texs e) {
    l = unfold(l, k); float2 d = edges(e, warp(l.xy, k), k.slice);
    float top = slab(d.x, l.z, s.thick + (s.whole ? 0 : s.boss) + k.pad, k.pad > 0 ? min(s.round, .008) : s.round);      // 眼睛很细，磨圆了会陷进脸里
    return s.whole ? top : min(top, slab(d.y - s.rim, l.z, s.thick, s.round));
}
/// live：这条光线碰得到哪几个零件
static float near(float3 p, uint live, constant Limb *k, constant Scene &s, Texs e, thread int &which) {
    float d = 1e3;
    for (uint m = live; m; m &= m - 1) {
        int i = ctz(m);
        float x = length(p - k[i].ball.xyz) - k[i].ball.w;      // 还在球外就用到球面的距离，不必查轮廓
        if (x < .04 && x < d) x = solid((k[i].inv * float4(p, 1)).xyz, k[i], s, e) * k[i].step;
        if (x < d) { d = x; which = i; }
    }
    return d;
}
/// 零件里这一点的颜色
static float3 dye(float3 l, constant Limb &k, constant Scene &s, Texs ink, Texs e, float px, float lod) {
    float2 a = warp(unfold(l, k).xy, k), d = edges(e, a, k.slice); float3 c = ink.sample(S, uv(a), uint(k.slice), level(lod)).rgb;
    if (s.whole) return c;
    // 露出底板颜色的地方：描边，以及图形围住的洞；没有描边时侧面仍是图形自己的颜色
    return mix(c, ink.sample(S, uv(clamp(a, -.4, .4)), uint(s.tile), level(lod)).rgb, smoothstep(-px * .6, px * .6, d.x) * (s.rim > 0 ? 1 : smoothstep(.0, -.006, d.y)));
}
/// 光线穿过一块玻璃：返回预乘的颜色和不透明度。far 是走了多远才从另一面出来；graze 是只擦到边
static float4 pass(float3 p, float3 D, constant Limb &k, constant Scene &s, Texs ink, Texs e, float px, bool graze, thread float &far) {
    float3x3 R = transpose(float3x3(k.inv[0].xyz, k.inv[1].xyz, k.inv[2].xyz));
    float3 l = (k.inv * float4(p, 1)).xyz, u = unfold(l, k);
    float w = l.x < k.bend.x ? -1 : 1, cf = cos(k.fold), sf = sin(k.fold);
    float2 a2 = warp(u.xy, k), d = edges(e, a2, k.slice); bool top = s.whole || d.x < 0; float h = max(.006, px);
    // 圆角只有一两个像素宽，逐点取法线会一格亮一格暗。按离轮廓多远来算，亮边才是连着的一条；被图形围在里面的轮廓不亮
    float2 ex = edges(e, a2 + float2(h, 0), k.slice) - edges(e, a2 - float2(h, 0), k.slice), ey = edges(e, a2 + float2(0, h), k.slice) - edges(e, a2 - float2(0, h), k.slice);
    float2 g = (top ? float2(ex.x, ey.x) : float2(ex.y, ey.y)) / (2 * h); g /= max(1., length(g));
    float m = saturate(1 + (top ? d.x : d.y - s.rim) / max(.011, px * 2.4)) * (top ? smoothstep(.05, .01, d.x - d.y) : 1.);
    float high = s.thick + (top && !s.whole ? s.boss : 0) + k.pad, side = smoothstep(high - s.round * .3, high - s.round, abs(u.z));
    float3 G = R * float3(cf * g.x, g.y, w * sf * g.x), Z = normalize(R * float3(-w * sf, 0, cf)), N = normalize(G * m * m * 1.2 + Z * clamp(-dot(Z, D) * 3, -1., 1.) + 1e-5);
    float3 v = (k.inv * float4(refract(D, N, 1 / 1.45), 0)).xyz; far = px * 2;
    if (!graze) for (int i = 0; i < 14; i++) { float x = -solid(l + v * far, k, s, e) * k.step; if (x < px * .25) break; far += max(x, px * .5); }
    float path = graze ? .7 : far / (2 * (s.thick + (s.whole ? 0 : s.boss))), lod = max(0., log2(px * ink.get_width())), low = pool((p - k.ball.xyz) / k.ball.w);
    float3 c = mix(dye(l, k, s, ink, e, px, max(lod, 3 * side)), dye(l + v * far, k, s, ink, e, px, 3), .2);       // 侧壁和背面的颜色取得柔和些，才没有条纹和重影
    float a = (1 - pow(1 - s.body, max(path, .5))) * (1 - 2.6 * (1 - s.body) * low * (1 - side));      // 越厚越浓，越往下越透
    float3 body = trim(m, G.xy, c * (.98 + .14 * low) + .04 * low);
    return float4(body * a + shine(normalize(N + float3(p.xy * .35, 0)), -D, c), a);        // 面微微弯一点，扫过去的光才有头有尾
}
/// mask 是图形的轮廓，后面垫着的系统玻璃照它裁
struct Sheet { float4 colour [[color(0)]], mask [[color(1)]]; };
fragment Sheet statue(Quad v [[stage_in]], constant Scene &s [[buffer(0)]], constant Limb *k [[buffer(1)]], Texs ink [[texture(1)]], Texs e [[texture(2)]]) {
    float3 O = float3(0, 0, s.eye), D = normalize(float3(v.q, -s.eye));
    float px = (length(dfdx(v.q)) + length(dfdy(v.q))) * .5, left = 1, open = 1;     // left：光还剩多少；open：没碰到图形的部分
    float4 front = 0; float t = 1e3, end = 0, was = 1e3, wasT = 0; int wasK = 0, layers = 0, skin = 0; uint live = 0;      // skin：还贴着刚算过的那块，1 是刚穿出来，2 是刚擦过去
    for (int i = 0; i < s.count; i++) {     // 在每个零件自己的坐标里看光线穿不穿过它的方盒，从最近的进、最远的出
        float3 o = (k[i].inv * float4(O, 1)).xyz - float3(k[i].box.xy, 0), v = (k[i].inv * float4(D, 0)).xyz, h = float3(k[i].box.zw, k[i].fold > 0 ? .5 : .08);
        float3 a = (-h - o) / v, b = (h - o) / v, lo = min(a, b), hi = max(a, b); float in_ = max(max(lo.x, lo.y), lo.z), out = min(min(hi.x, hi.y), hi.z);
        if (in_ < out) { live |= 1u << i; t = min(t, in_); end = max(end, out); }
    }
    for (int n = 0; n < 96 && t < end && layers < 4 && left > .03; n++) {
        float3 p = O + D * t; int w = 0; float d = near(p, live, k, s, e, w) + px * .5, far;
        if (skin) { if (d > px * .7) { skin = 0; was = 1e3; } else if (skin == 1 || d > -px * .3) { t += px; continue; } }      // 离开这块的表面再找下一块，否则一条边会算好几遍
        if (d < px * .04) { float4 c = pass(p, D, k[w], s, ink, e, px, false, far); front += c * left; left *= 1 - c.a; open = 0; t += far + px; skin = 1; layers++; continue; }
        if (d > was && was < px) {      // 擦着一条边过去：按擦到多少算
            float a = 1 - was / px; float4 c = pass(O + D * wasT, D, k[wasK], s, ink, e, px, true, far) * a; front += c * left; left *= 1 - c.a; open *= 1 - a;
            t += px; skin = 2; layers++; continue;
        }
        was = d; wasT = t; wasK = w; t += max(d * .92, px * .2);
    }
    if (s.shadow > 0 && open > 0) { float4 sh = cast(float3(v.q, -.2), normalize(float3(-.06, .40, 1)), ink, e, k, s, true); front += float4(shade(sh.rgb, .55), 1) * sh.a * .30 * s.shadow * open; }
    return { front * s.alpha, float4(1 - open) * s.alpha };
}

// ---- 小东西 ----
struct Speck { float4 at, colour, look; };
struct Dot { float4 at [[position]]; float2 q; float4 colour; float2 look; };
vertex Dot scatter(uint i [[vertex_id]], uint n [[instance_id]], constant Speck *k [[buffer(0)]], constant float2 &view [[buffer(2)]]) {
    Speck s = k[n]; float2 q = (float2(i & 1, i >> 1) * 2 - 1) * 1.15, r = q * s.at.zw; float c = cos(s.look.x), f = sin(s.look.x);
    return { float4((s.at.xy + float2(r.x * c - r.y * f, r.x * f + r.y * c)) / view * 2 - 1, 0, 1), q, s.colour, s.look.xy };
}
fragment float4 speck(Dot v [[stage_in]]) {
    float r = length(v.q), w = fwidth(r); float3 L = normalize(float3(-.38, .78, .9));
    if (v.look.y > 1.5) {       // 雾和影子：中间浓、四周淡
        float a = v.colour.a * pow(saturate(1 - r * r), v.look.y > 2.5 ? 1.6 : 2.2);
        return float4(v.colour.rgb, 1) * a;
    }
    float a = smoothstep(1 + w * .5, 1 - w * .5, r) * v.colour.a; if (a <= 0) return 0;
    float c = cos(v.look.x), f = sin(v.look.x); float2 n2 = float2(v.q.x * c - v.q.y * f, v.q.x * f + v.q.y * c);
    float3 N = float3(n2, sqrt(saturate(1 - r * r))), V = float3(0, 0, 1);
    float glint = smoothstep(.93, .985, dot(N, normalize(L + V)));
    if (v.look.y > .5) {        // 水：中间透，边上亮
        float rim = pow(r, 3.); return (float4(mix(v.colour.rgb, float3(1), rim * .45), 1) * mix(.62, .95, rim) + float4(glint)) * a;
    }
    float3 k = v.colour.rgb * (.86 + .34 * pool(float3(n2, 0))) + shine(N, V, v.colour.rgb);
    return float4(k, 1) * a;
}
"""
