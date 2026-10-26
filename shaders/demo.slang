// A user pipeline: concepts, materials and passes. Nothing here
// mentions entry points, bindings or pass order; the engine derives them.
// The passes are declared out of order on purpose.
import engine;

// ===== Passes =====

/// Tonemaps the lit image onto the window.
struct PresentPass : IFullscreenPass
{
    Sampler2D hdr;
    float exposure;

    struct Output { float4 screen; }
    Output shade(float2 uv)
    {
        float3 c = hdr.Sample(uv).rgb * exposure;
        c = c / (1 + c);                    // Reinhard
        c = pow(c, float3(1.0 / 2.2));      // gamma
        return { float4(c, 1) };
    }
}

/// Deferred lighting: one light plus ambient.
struct LightingPass<L : ILight> : IFullscreenPass
{
    ConstantBuffer<L> light;
    Sampler2D albedo, normal, position;
    Sampler2D shadow;                       // rendered by ShadowPass from the same light
    float  shadowBias;
    float3 ambient;
    float3 sky;

    struct Output { [RGBA16F] float4 hdr; }
    Output shade(float2 uv)
    {
        float4 a = albedo.Sample(uv);
        if (a.a == 0)                       // nothing was drawn here
            return { float4(sky, 1) };
        float3 n   = normalize(normal.Sample(uv).xyz);
        float3 p   = position.Sample(uv).xyz;
        LightData l = light.incoming(p);
        float  ndl  = saturate(dot(n, l.dir));
        return { float4(a.rgb * (ambient + l.color * ndl * visibility(p)), 1) };
    }

    /// 1 when the light reaches world position p, 0 in shadow; 3x3 PCF.
    float visibility(float3 p)
    {
        float4 clip = mul(light.shadowView().viewProj, float4(p, 1));
        float3 ndc  = clip.xyz / clip.w;
        float2 suv  = ndc.xy * 0.5 + 0.5;
        float  d    = ndc.z * 0.5 + 0.5;
        if (any(suv < 0) || any(suv > 1) || d > 1)
            return 1;
        float2 texel = 1 / size(shadow);
        float sum = 0;
        for (int y = -1; y <= 1; y++)
            for (int x = -1; x <= 1; x++)
            {
                float stored = shadow.Sample(suv + float2(x, y) * texel).r;
                // 0 = nothing drawn there; otherwise ShadowPass stored 1 + depth
                sum += (stored == 0 || d - shadowBias <= stored - 1) ? 1 : 0;
            }
        return sum / 9;
    }
}

/// Draws IXRay objects where something else hides them, over the lit image.
[Blend(BlendMode.AlphaOver)]      // drawn over the lit image
[Depth(CompareOp.Always, false)]  // shows what is hidden: no depth test
struct XRayPass<M : IXRay> : IObjectPass
{
    typealias Material = M;
    ConstantBuffer<M> material;
    ViewData view;
    Sampler2D albedo, position;

    struct Output { [RGBA16F] float4 hdr; }
    Output shade(Surface s)
    {
        float2 uv = s.fragCoord.xy / size(position);
        if (albedo.Sample(uv).a == 0)
            discard;                                    // nothing in front
        float3 visible = position.Sample(uv).xyz;
        if (distance(view.position, s.vertex.worldPos) <= distance(view.position, visible) + 0.01)
            discard;                                    // this part isn't hidden
        XRayData x = material.xray(s);
        if (!x.visible)
            discard;                                    // this object isn't x-rayed right now
        float scan = 0.65 + 0.35 * sin(s.vertex.worldPos.y * 30 - frame.time * 4);
        return { float4(x.color * scan, 1) };
    }
}

// GBufferPass is an ObjectPass, that means that every object (mesh) with a
// material participating in this pass gets a draw call.
struct GBufferPass<M : ILit> : IObjectPass
{
    typealias Material = M;
    ConstantBuffer<M> material;
    ViewData view;

    struct Output
    {
        float4 albedo;
        [RGBA16F] float4 normal;
        [RGBA16F] float4 position;
    }
    Output shade(Surface s)
    {
        // call the material's lit method that comes from implementing ILit
        // to get the necessary data to fill the GBuffer
        LitData l = material.lit(s);
        return { float4(l.albedo, 1), float4(l.normal, 0), float4(s.vertex.worldPos, 1) };
    }
}

/// Renders depth as seen from the light.
struct ShadowPass<M : IShadowCaster, L : ILight> : IObjectPass
{
    typealias Material = M;
    ConstantBuffer<M> material;
    ConstantBuffer<L> light;
    property ViewData view { get { return light.shadowView(); } }

    struct Output { [R32F] float4 shadow; }
    Output shade(Surface s)
    {
        if (material.shadow(s).alpha < 0.5)
            discard;                                    // cutouts cast no shadow
        float4 clip = mul(view.viewProj, float4(s.vertex.worldPos, 1));
        float  depth = clip.z / clip.w * 0.5 + 0.5;
        return { float4(1 + depth, 0, 0, 0) };      // 0 stays "nothing here"
    }
}

// ===== Concepts =====

struct LitData { float3 albedo; float3 normal; }

interface ILit : IMaterial { LitData lit(Surface s); }

struct XRayData { float3 color; bool visible; }

interface IXRay : IMaterial { XRayData xray(Surface s); }

struct ShadowData { float alpha; }

interface IShadowCaster : IMaterial { ShadowData shadow(Surface s); }

struct LightData { float3 color; float3 dir; }  // radiance reaching a point, and the direction to the light

interface ILight
{
    ViewData shadowView();                      // where its shadow map is rendered from
    LightData incoming(float3 p);
}

// Every lit material casts an opaque shadow unless it says otherwise.
extension<T : ILit> T : IShadowCaster
{
    ShadowData shadow(Surface s) { return { 1.0 }; }
}

//===== Materials

struct EnemyMaterial : ILit, IXRay
{
    float3 color; // these are all uniforms
    float3 xrayColor;
    bool xrayVisible;

    LitData lit(Surface s)
    {
        // this material wants to participate in lighting, so it provides the required data
        // for the pass(es) that do that
        return { color, s.vertex.normal };
    }

    XRayData xray(Surface s)
    {
        // a material can participate in more than one "feature"/"aspect" of rendering;
        // e.g. objects with this material also gets drawn in the X-Ray pass
        return { xrayColor, xrayVisible };
    }
}

struct CheckerMaterial : ILit
{
    float3 colorA;
    float3 colorB;
    float  scale;
    LitData lit(Surface s)
    {
        float2 cell = floor(s.vertex.uv * scale);
        bool odd = fmod(cell.x + cell.y, 2) != 0;
        return { odd ? colorA : colorB, s.vertex.normal };
    }
}

struct PulseMaterial : ILit
{
    float3 color;
    float  speed;
    LitData lit(Surface s)
    {
        float glow = 0.6 + 0.4 * sin(frame.time * speed);
        return { color * glow, s.vertex.normal };
    }
}

//===== Lights

struct DirectionalLight : ILight
{
    ViewData view;                              // an orthographic view along the light
    float3 direction;
    float3 color;

    ViewData shadowView() { return view; }

    LightData incoming(float3 p)
    {
        return { color, normalize(-direction) };
    }
}
