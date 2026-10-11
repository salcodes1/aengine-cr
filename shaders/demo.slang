// A user pipeline: concepts, materials, framebuffers and passes. Nothing here
// mentions entry points, bindings or pass order; the engine derives them.
// The passes are declared out of order on purpose.
import engine;

// ===== Passes =====

/// Tonemaps the lit image onto the window.
struct PresentPass : IFullscreenPass
{
    HDRBuffer<Read> hdr;
    float exposure;

    typealias Output = Screen<Write>;
    Output shade(float2 uv)
    {
        float3 c = hdr.color.sample(uv).rgb * exposure;
        c = c / (1 + c);                    // Reinhard
        c = pow(c, float3(1.0 / 2.2));      // gamma
        Output o;
        o.color = Target<Write, RGBA8>(float4(c, 1));
        return o;
    }
}

/// Deferred lighting: one directional light plus ambient.
struct LightingPass : IFullscreenPass
{
    GBuffer<Read>   gbuffer;
    ShadowMap<Read> shadow;
    float4x4 lightViewProj;
    float  shadowBias;
    float3 lightDir;
    float3 lightColor;
    float3 ambient;
    float3 sky;

    typealias Output = HDRBuffer<Write>;
    Output shade(float2 uv)
    {
        float4 albedo = gbuffer.albedo.sample(uv);
        Output o;
        if (albedo.a == 0)                  // nothing was drawn here
        {
            o.color = Target<Write, RGBA16F>(float4(sky, 1));
            return o;
        }
        float3 n   = normalize(gbuffer.normal.sample(uv).xyz);
        float3 p   = gbuffer.position.sample(uv).xyz;
        float  ndl = saturate(dot(n, normalize(-lightDir)));
        o.color = Target<Write, RGBA16F>(float4(albedo.rgb * (ambient + lightColor * ndl * lit(p)), 1));
        return o;
    }

    /// 1 when the light reaches world position p, 0 in shadow; 3x3 PCF.
    float lit(float3 p)
    {
        float4 clip = mul(lightViewProj, float4(p, 1));
        float3 ndc  = clip.xyz / clip.w;
        float2 suv  = ndc.xy * 0.5 + 0.5;
        float  d    = ndc.z * 0.5 + 0.5;
        if (any(suv < 0) || any(suv > 1) || d > 1)
            return 1;
        float2 texel = 1 / shadow.depth.size();
        float sum = 0;
        for (int y = -1; y <= 1; y++)
            for (int x = -1; x <= 1; x++)
            {
                float stored = shadow.depth.sample(suv + float2(x, y) * texel).r;
                // 0 = nothing drawn there; otherwise ShadowPass stored 1 + depth
                sum += (stored == 0 || d - shadowBias <= stored - 1) ? 1 : 0;
            }
        return sum / 9;
    }
}

/// Draws IXRay objects where something else hides them, over the lit image.
struct XRayPass<M : IXRay> : IObjectPass<M>
{
    GBuffer<Read> gbuffer;
    float3 cameraPos;

    typealias Output = HDRBuffer<Write>;
    float4x4 viewProj(ObjectData object) { return object.viewProj; }
    Output shade(MaterialInput input, M material)
    {
        float2 uv = input.fragCoord.xy / gbuffer.position.size();
        if (gbuffer.albedo.sample(uv).a == 0)
            discard;                                    // nothing in front
        float3 visible = gbuffer.position.sample(uv).xyz;
        if (distance(cameraPos, input.worldPos) <= distance(cameraPos, visible) + 0.01)
            discard;                                    // this part isn't hidden
        XRayData x = material.xray(input);
        if (!x.visible)
            discard;                                    // this object isn't x-rayed right now
        float scan = 0.65 + 0.35 * sin(input.worldPos.y * 30 - input.time * 4);
        Output o;
        o.color = Target<Write, RGBA16F>(float4(x.color * scan, 1));
        return o;
    }
}

/// Writes every lit object into the G-buffer.
struct GBufferPass<M : ILit> : IObjectPass<M>
{
    typealias Output = GBuffer<Write>;
    float4x4 viewProj(ObjectData object) { return object.viewProj; }
    Output shade(MaterialInput input, M material)
    {
        LitData s = material.lit(input);
        Output o;
        o.albedo   = Target<Write, RGBA8>(float4(s.albedo, 1));
        o.normal   = Target<Write, RGBA16F>(float4(s.normal, 0));
        o.position = Target<Write, RGBA16F>(float4(input.worldPos, 1));
        return o;
    }
}

/// Renders depth as seen from the light.
struct ShadowPass<M : IShadowCaster> : IObjectPass<M>
{
    float4x4 lightViewProj;

    typealias Output = ShadowMap<Write>;
    float4x4 viewProj(ObjectData object) { return lightViewProj; }
    Output shade(MaterialInput input, M material)
    {
        if (material.shadow(input).alpha < 0.5)
            discard;                                    // cutouts cast no shadow
        float4 clip = mul(lightViewProj, float4(input.worldPos, 1));
        float  depth = clip.z / clip.w * 0.5 + 0.5;
        Output o;
        o.depth = Target<Write, R32F>(float4(1 + depth, 0, 0, 0));   // 0 stays "nothing here"
        return o;
    }
}

// ===== Framebuffers =====

struct GBuffer<A : IAccess>
{
    Target<A, RGBA8>   albedo;
    Target<A, RGBA16F> normal;
    Target<A, RGBA16F> position;
}

struct ShadowMap<A : IAccess>
{
    Target<A, R32F> depth;
}

struct HDRBuffer<A : IAccess>
{
    Target<A, RGBA16F> color;
}

// ===== Concepts =====

struct LitData { float3 albedo; float3 normal; }

interface ILit : IMaterial { LitData lit(MaterialInput input); }

struct XRayData { float3 color; bool visible; }

interface IXRay : IMaterial { XRayData xray(MaterialInput input); }

struct ShadowData { float alpha; }

interface IShadowCaster : IMaterial { ShadowData shadow(MaterialInput input); }

// Every lit material casts an opaque shadow unless it says otherwise.
extension<T : ILit> T : IShadowCaster
{
    ShadowData shadow(MaterialInput input) { return { 1.0 }; }
}

// ===== Materials =====

/// A single color; can be seen through walls when xrayVisible is set.
struct PlainMaterial : ILit, IXRay
{
    float3 color;
    float3 xrayColor;
    bool   xrayVisible;
    LitData  lit(MaterialInput input)  { return { color, input.normal }; }
    XRayData xray(MaterialInput input) { return { xrayColor, xrayVisible }; }
}

struct CheckerMaterial : ILit
{
    float3 colorA;
    float3 colorB;
    float  scale;
    LitData lit(MaterialInput input)
    {
        float2 cell = floor(input.uv * scale);
        bool odd = fmod(cell.x + cell.y, 2) != 0;
        return { odd ? colorA : colorB, input.normal };
    }
}

struct PulseMaterial : ILit
{
    float3 color;
    float  speed;
    LitData lit(MaterialInput input)
    {
        float glow = 0.6 + 0.4 * sin(input.time * speed);
        return { color * glow, input.normal };
    }
}
