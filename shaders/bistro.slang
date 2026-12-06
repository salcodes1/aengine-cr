// reference: https://learnopengl.com/PBR/Theory
// https://learnopengl.com/PBR/Lighting
// https://learnopengl.com/Advanced-Lighting/SSAO
import engine;

static const float PI = 3.1415;

// ===== Passes =====

struct SkyPass : IFullscreenPass
{
    Sampler2D hdri;

    static const float FOV = radians(80.0 / 2.0);
    static const float ASPECT = 16.0 / 9.0;

    struct Output { float4 screen; }
    Output shade(float2 uv)
    {
        float2 ndc = uv * 2.0 - 1.0;
        float3 dir = normalize(float3(ndc.x * tan(FOV) * ASPECT, ndc.y * tan(FOV), -1.0));
        dir = mul(transpose((float3x3)view.view), dir); // get inv_rotation from view matrix
        return { float4(hdri.Sample(dirToEquirect(dir)).rgb, 1.0) };
    }
}

struct ShadowPass : IObjectPass
{
    struct Output { [R32F] float4 shadow; }
    Output shade(Surface s)
    {
        float4 clip = mul(view.viewProj, float4(s.vertex.worldPos, 1));
        return { float4(1 + clip.z / clip.w * 0.5 + 0.5, 0, 0, 0) };
    }
}

struct GBufferPass<M : IPBR> : IObjectPass
{
    ConstantBuffer<M> material;

    struct Output
    {
        [RGBA32F] float4 position;
        [RGBA32F] float4 normal;
        float4 albedoRoughness; // rgb=albedo, a=roughness
        float4 metallic;        // r=metallic
    }
    Output shade(Surface s)
    {
        PBRData p = material.pbr(s);

        // alpha scissor for transparent textures
        if (p.alpha < 0.1)
            discard;

        return { float4(s.vertex.worldPos, 1), float4(p.normal, 0), float4(p.albedo, p.roughness), float4(p.metallic, 0, 0, 0) };
    }
}

struct CompositionPass<L : ILight> : IFullscreenPass
{
    ConstantBuffer<L> light;
    Sampler2D position, normal, albedoRoughness, metallic;
    Sampler2D shadow;
    Sampler2D hdri;
    int mode;

    struct Output { float4 screen; }
    Output shade(float2 uv)
    {
        float3 N_raw = normal.Sample(uv).rgb;
        if (length(N_raw) < 0.1)
            discard;

        if (mode == 2)
            return { float4(N_raw * 0.5 + 0.5, 1.0) };
        else if (mode == 3)
            return { float4(albedoRoughness.Sample(uv).rgb, 1.0) };
        else if (mode == 4)
            return { float4(metallic.Sample(uv).rrr, 1.0) };
        else if (mode == 5)
        {
            float ao = computeSSAO(uv, toView(position.Sample(uv).rgb, 1.0), normalize(toView(N_raw, 0.0)));
            return { float4(float3(ao), 1.0) };
        }

        float3 pos = position.Sample(uv).rgb;
        float3 N = normalize(N_raw);
        float4 alb_r = albedoRoughness.Sample(uv);
        float metal = metallic.Sample(uv).r;

        float3 albedo = alb_r.rgb;
        float rough = max(alb_r.a, 0.05);

        LightData sun = light.incoming(pos);
        float3 V = normalize(view.position - pos);
        float3 H = normalize(V + sun.dir);
        float NdotL = max(dot(N, sun.dir), 0.0);

        float3 F0 = lerp(float3(0.04), albedo, metal);
        float3 F = FresnelSchlick(max(dot(H, V), 0.0), F0);

        float3 specular = (DistributionGGX(N, H, rough) * GeometrySmith(N, V, sun.dir, rough) * F) / max(4.0 * max(dot(N, V), 0.0) * NdotL, 0.001);

        float3 kD = (1.0 - F) * (1.0 - metal);
        float3 diffuse = kD * albedo / PI;

        float ao = computeSSAO(uv, toView(pos, 1.0), normalize(toView(N, 0.0)));
        float3 sky = hdri.Sample(dirToEquirect(reflect(-V, N))).rgb * F * (1.0 - rough);
        float3 ambient = (diffuse + sky) * 0.5;

        float lit = shadowFactor(pos, N, sun.dir);
        float3 color = ((diffuse + specular) * sun.color * NdotL * lit + ambient) * ao;

        color = ACESFilm(color);
        color = colorGrade(color);
        color = pow(color, float3(1.0 / 2.2));

        return { float4(color, 1.0) };
    }

    float3 toView(float3 v, float w)
    {
        return mul(view.view, float4(v, w)).xyz;
    }

    float shadowFactor(float3 world_pos, float3 N, float3 L)
    {
        float4 lsp = mul(light.shadowView().viewProj, float4(world_pos, 1.0));
        float3 proj = lsp.xyz / lsp.w;
        proj = proj * 0.5 + 0.5;

        bool outside_frustum = proj.z > 1.0 || proj.x < 0.0 || proj.x > 1.0 || proj.y < 0.0 || proj.y > 1.0;

        if (outside_frustum)
            return 1.0;

        float bias = max(0.005 * (1.0 - dot(N, L)), 0.001);
        float2 texel = 1.0 / size(shadow) * 3.0;
        float lit = 0.0;

        for (int x = -2; x <= 2; x++)
        {
            for (int y = -2; y <= 2; y++)
            {
                float stored = shadow.Sample(proj.xy + float2(x, y) * texel).r;
                lit += (stored == 0 || proj.z - bias <= stored - 1) ? 1.0 : 0.0;
            }
        }

        return lit / 25.0;
    }

    float computeSSAO(float2 uv, float3 view_pos, float3 view_N)
    {
        float occlusion = 0.0;

        for (int i = 0; i < 32; i++)
        {
            float r = hash(uv + view_pos.xy + float(i) * 0.1);
            float theta = hash(uv + float(i) * 0.2) * 2.0 * PI;
            float2 sample_uv = uv + float2(cos(theta), sin(theta)) * r * 0.01;

            if (sample_uv.x < 0.0 || sample_uv.x > 1.0 || sample_uv.y < 0.0 || sample_uv.y > 1.0)
                continue;

            float3 sample_pos = toView(position.Sample(sample_uv).rgb, 1.0);

            float3 sample_N = normalize(toView(normal.Sample(sample_uv).rgb, 0.0));
            if (distance(sample_pos, view_pos) > 10)
                continue;

            float range = smoothstep(0.0, 1.0, 0.5 / distance(view_pos, sample_pos));
            float NdotN = dot(view_N, sample_N);
            if (abs(NdotN) > 0.95)
                continue;

            occlusion += (sample_pos.z >= view_pos.z + 0.025 ? 1.0 : 0.0) * range;
        }
        return 1.0 - occlusion / 32.0;
    }
}

// ===== Concepts =====

struct PBRData { float3 albedo; float alpha; float3 normal; float roughness; float metallic; }

interface IPBR : IMaterial { PBRData pbr(Surface s); }

struct LightData { float3 color; float3 dir; }

interface ILight
{
    ViewData shadowView();
    LightData incoming(float3 p);
}

//===== Materials

struct PBRMaterial : IPBR
{
    Sampler2D albedoMap;
    Sampler2D normalMap;
    float metallic;
    float roughness;

    PBRData pbr(Surface s)
    {
        float4 albedo = albedoMap.Sample(s.vertex.uv);
        return { albedo.rgb, albedo.a, sampleNormalMap(s.vertex.uv, normalize(s.vertex.normal)), roughness, metallic };
    }

    float3 sampleNormalMap(float2 uv, float3 surface_normal)
    {
        float3 n = normalMap.Sample(uv).rgb * 2.0 - 1.0;

        float3 up = abs(surface_normal.z) < 0.999 ? float3(0, 0, 1) : float3(1, 0, 0);
        float3 right = normalize(cross(up, surface_normal));
        float3 fwd = cross(surface_normal, right);

        return normalize(right * n.x + fwd * n.y + surface_normal * n.z);
    }
}

//===== Lights

struct DirectionalLight : ILight
{
    ViewData view;
    float3 direction;
    float3 color;

    ViewData shadowView() { return view; }

    LightData incoming(float3 p)
    {
        return { color, normalize(-direction) };
    }
}

//==== UI

struct UIRect {
    float2 tl, br;
}

interface IUIRectShading {
    float4 shade(float2 uv);
}

[Blend(BlendMode.AlphaOver)]
struct UIRectPass<T: IUIRectShading> : IFullscreenPass {
    ConstantBuffer<UIRect> bbox;
    ConstantBuffer<T> rect;

    struct Output {
        float4 color;
    }

    Output shade(float2 uv) {
        if (uv.x < bbox.tl.x || uv.y < bbox.tl.y || uv.x > bbox.br.x || uv.y > bbox.br.y) {
            return Output(float4(0.0));
        }

        // pass UV coordinates in local space for the rect
        return Output(rect.shade((uv - bbox.tl) / (bbox.br - bbox.tl)));
    }
}

//=== UI Shaders

struct UIRectSolid : IUIRectShading {
    struct Settings {
        float4 color;
    }
    ConstantBuffer<Settings> ui_settings;

    float4 shade(float2 uv) {
        return float4(ui_settings.color);
    }
}

[Blend(BlendMode.AlphaOver)]
struct UITextLineRender : IUIRectShading {
    struct TextData {
        uint length;
        uint text[256];
        float4 color;
    }
    Sampler2D fontAtlas;
    ConstantBuffer<TextData> textData;

    float2 uvForChar(uint ch, float2 uv) {
        int index = int(ch) - 32;
        float col = index % 16;
        float row = 5 - (index / 16);

        return (float2(col, row) + uv) / float2(16.0, 6.0);
    }

    float4 shade(float2 uv) {
        if (textData.length == 0) {
            return float4(0.0);
        }
        float x = uv.x * textData.length;
        uint index = min(uint(floor(x)), textData.length - 1);
        float2 charUV = float2(frac(x), uv.y);
        float alpha = fontAtlas.Sample(uvForChar(textData.text[index], charUV)).r;
        return float4(textData.color.rgb, textData.color.a * alpha);
    }
}

[Blend(BlendMode.Additive)]
struct UIGraph : IUIRectShading {
    static const uint N = 128;
    static const float lineWidth = 0.03;

    struct Data {
        uint head;
        float samples[N];
        float maxValue;
        float refValue;
        float4 bgColor;
        float4 fillColor;
        float4 lineColor;
    }
    ConstantBuffer<Data> graphData;

    float4 shade(float2 uv) {
        float fx = uv.x * (N - 1);
        uint fxd = min(uint(fx), N - 2);
        uint cur = floor((graphData.head + fxd) % N);
        uint nxt = (cur + 1) % N;

        // get value (y-axis) for the current uv (interpolate between floor sample and next sample)
        float h = lerp(graphData.samples[cur], graphData.samples[nxt], fx - float(fxd)) / graphData.maxValue;

        // draw line width (when uv height is within linewWidth of sampled height)
        if (abs(uv.y - h) < lineWidth) {
            return graphData.lineColor;
        }

        // if uv height is smaller, means we're below the graph so draw fill gradient
        if (uv.y < h) {
            float fade = uv.y;
            return float4(graphData.fillColor.rgb, graphData.fillColor.a * fade);
        }

        // draw reference line (atp uv height is below ref)
        float refY = graphData.refValue / max(graphData.maxValue, 0.001);
        if (abs(uv.y - refY) < 0.01) {
            return float4(1.0, 1.0, 1.0, 0.25);
        }

        // else just draw background
        return graphData.bgColor;
    }
}

// ===== Shading functions

// useful ref: https://stackoverflow.com/questions/47819607/convert-cubemap-coordinates-to-equivalents-in-equirectangular
float2 dirToEquirect(float3 dir)
{
    return float2(atan2(dir.z, dir.x) / (2.0 * PI) + 0.5, 1.0 - (asin(clamp(dir.y, -1.0, 1.0)) / PI + 0.5));
}

float DistributionGGX(float3 N, float3 H, float roughness)
{
    float a2 = pow(roughness, 4.0);
    float NdotH2 = pow(max(dot(N, H), 0.0), 2.0);
    float denom = NdotH2 * (a2 - 1.0) + 1.0;
    return a2 / (PI * denom * denom);
}

float GeometrySmith(float3 N, float3 V, float3 L, float roughness)
{
    float k = pow(roughness + 1.0, 2.0) / 8.0;
    float ggx1 = max(dot(N, V), 0.0);
    ggx1 = ggx1 / (ggx1 * (1.0 - k) + k);
    float ggx2 = max(dot(N, L), 0.0);
    ggx2 = ggx2 / (ggx2 * (1.0 - k) + k);
    return ggx1 * ggx2;
}

float3 FresnelSchlick(float cosTheta, float3 F0)
{
    return F0 + (1.0 - F0) * pow(clamp(1.0 - cosTheta, 0.0, 1.0), 5.0);
}

float hash(float2 p)
{
    return frac(sin(dot(p, float2(127.1, 311.7))) * 43758.5453);
}

// https://knarkowicz.wordpress.com/2016/01/06/aces-filmic-tone-mapping-curve/
float3 ACESFilm(float3 x)
{
    float a = 2.51;
    float b = 0.03;
    float c = 2.43;
    float d = 0.59;
    float e = 0.14;
    return clamp((x * (a * x + b)) / (x * (c * x + d) + e), 0.0, 1.0);
}

// https://github.com/hughsk/glsl-luma/blob/master/index.glsl
float3 colorGrade(float3 color)
{
    float luma = dot(color, float3(0.299, 0.587, 0.114));
    return color * lerp(float3(0.85, 0.9, 1.25), float3(1.15, 1.02, 0.85), luma);
}