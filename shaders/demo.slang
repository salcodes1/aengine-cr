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

    typealias Framebuffer = Screen<Write>;
    Framebuffer shade(float2 uv)
    {
        float3 c = hdr.color.sample(uv).rgb * exposure;
        c = c / (1 + c);                    // Reinhard
        c = pow(c, float3(1.0 / 2.2));      // gamma
        Framebuffer o;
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

    typealias Framebuffer = HDRBuffer<Write>;
    Framebuffer shade(float2 uv)
    {
        float4 albedo = gbuffer.albedo.sample(uv);
        Framebuffer o;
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
struct XRayPass<M : IXRay> : IObjectPass
{
    typealias Material = M;
    ConstantBuffer<ObjectData> object;
    ConstantBuffer<M> material;
    GBuffer<Read> gbuffer;
    float3 cameraPos;

    typealias ObjectVertex = StandardObjectPassVertexData;
    typealias Framebuffer = HDRBuffer<Write>;
    float4x4 viewProj(ObjectData object) { return object.viewProj; }
    Framebuffer shade(ObjectVertex v, FragmentContext input, M material)
    {
        float2 uv = input.fragCoord.xy / gbuffer.position.size();
        if (gbuffer.albedo.sample(uv).a == 0)
            discard;                                    // nothing in front
        float3 visible = gbuffer.position.sample(uv).xyz;
        if (distance(cameraPos, v.worldPos) <= distance(cameraPos, visible) + 0.01)
            discard;                                    // this part isn't hidden
        XRayData x = material.xray(v, input);
        if (!x.visible)
            discard;                                    // this object isn't x-rayed right now
        float scan = 0.65 + 0.35 * sin(v.worldPos.y * 30 - input.time * 4);
        Framebuffer o;
        o.color = Target<Write, RGBA16F>(float4(x.color * scan, 1));
        return o;
    }
}

// GBufferPass is an ObjectPass, that means that every object (mesh) with a
// material participating in this pass gets a draw call.
struct GBufferPass<M : ILit> : IObjectPass
{
    typealias Material = M;
    ConstantBuffer<ObjectData> object;
    ConstantBuffer<M> material;
    typealias ObjectVertex = StandardObjectPassVertexData;
    typealias Framebuffer = GBuffer<Write>;
    float4x4 viewProj(ObjectData object) { return object.viewProj; }

    Framebuffer shade(ObjectVertex v, FragmentContext input, M material)
    {
        // call the material's lit method that comes from implementing ILit
        // to get the necessary data to fill the GBuffer
        LitData s = material.lit(v, input);
        Framebuffer o;
        o.albedo   = Target<Write, RGBA8>(float4(s.albedo, 1));
        o.normal   = Target<Write, RGBA16F>(float4(s.normal, 0));
        o.position = Target<Write, RGBA16F>(float4(v.worldPos, 1));
        return o;
    }
}

/// Renders depth as seen from the light.
struct ShadowPass<M : IShadowCaster> : IObjectPass
{
    typealias Material = M;
    ConstantBuffer<ObjectData> object;
    ConstantBuffer<M> material;
    float4x4 lightViewProj;

    typealias ObjectVertex = StandardObjectPassVertexData;
    typealias Framebuffer = ShadowMap<Write>;
    float4x4 viewProj(ObjectData object) { return lightViewProj; }
    Framebuffer shade(ObjectVertex v, FragmentContext input, M material)
    {
        if (material.shadow(v, input).alpha < 0.5)
            discard;                                    // cutouts cast no shadow
        float4 clip = mul(lightViewProj, float4(v.worldPos, 1));
        float  depth = clip.z / clip.w * 0.5 + 0.5;
        Framebuffer o;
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

interface ILit : IMaterial { LitData lit(StandardObjectPassVertexData v, FragmentContext input); }

struct XRayData { float3 color; bool visible; }

interface IXRay : IMaterial { XRayData xray(StandardObjectPassVertexData v, FragmentContext input); }

struct ShadowData { float alpha; }

interface IShadowCaster : IMaterial { ShadowData shadow(StandardObjectPassVertexData v, FragmentContext input); }

// Every lit material casts an opaque shadow unless it says otherwise.
extension<T : ILit> T : IShadowCaster
{
    ShadowData shadow(StandardObjectPassVertexData v, FragmentContext input) { return { 1.0 }; }
}

//===== Materials

struct EnemyMaterial : ILit, IXRay
{
    float3 color; // these are all uniforms
    float3 xrayColor;
    bool xrayVisible;

    LitData lit(StandardObjectPassVertexData v, FragmentContext input)
    {
        // this material wants to participate in lighting, so it provides the required data
        // for the pass(es) that do that
        return LitData(color, v.normal);
    }

    XRayData xray(StandardObjectPassVertexData v, FragmentContext input)
    {
        // a material can participate in more than one "feature"/"aspect" of rendering;
        // e.g. objects with this material also gets drawn in the X-Ray pass
        return XRayData(xrayColor, xrayVisible);
    }
}

struct CheckerMaterial : ILit
{
    float3 colorA;
    float3 colorB;
    float  scale;
    LitData lit(StandardObjectPassVertexData v, FragmentContext input)
    {
        float2 cell = floor(v.uv * scale);
        bool odd = fmod(cell.x + cell.y, 2) != 0;
        return { odd ? colorA : colorB, v.normal };
    }
}

struct PulseMaterial : ILit
{
    float3 color;
    float  speed;
    LitData lit(StandardObjectPassVertexData v, FragmentContext input)
    {
        float glow = 0.6 + 0.4 * sin(input.time * speed);
        return { color * glow, v.normal };
    }
}
