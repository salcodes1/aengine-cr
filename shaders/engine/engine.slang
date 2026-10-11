module engine;

__include entrypoints;

// ---------------------------------------------------------------------------
// Framebuffers
//
// A framebuffer is a user struct generic over its access mode, whose fields
// are Targets:
//
//     struct GBuffer<A : IAccess> { Target<A, RGBA8> albedo; Target<A, RGBA16F> normal; }
//
// GBuffer<Read> as a pass field means the pass samples it; GBuffer<Write> as a
// pass's Output means the pass renders into it. The engine derives pass order
// from these reads and writes.
// ---------------------------------------------------------------------------

public interface IFormat {}
public struct RGBA8   : IFormat {}
public struct RGBA16F : IFormat {}
public struct RGB10A2 : IFormat {}
public struct R32F    : IFormat {}

public interface IAccess { associatedtype Data; }
public struct Read  : IAccess { public typealias Data = Sampler2D<float4>; }
public struct Write : IAccess { public typealias Data = float4; }

public struct Target<A : IAccess, F : IFormat> { public A.Data data; }
public extension<F : IFormat> Target<Read, F>
{
    public float4 sample(float2 uv) { return data.Sample(uv); }

    public float2 size()
    {
        float w, h;
        data.GetDimensions(w, h);
        return float2(w, h);
    }
}

public extension<F : IFormat> Target<Write, F>
{
    public __init(float4 value) { data = value; }
}

public struct Screen<A : IAccess>
{
    public Target<A, RGBA8> color;
}

public interface IMaterial {}

public struct MaterialInput
{
    public float2 uv;
    public float3 normal;
    public float3 worldPos;
    public float  time;
    public float4 fragCoord;
}

// ---------------------------------------------------------------------------
// Passes
// ---------------------------------------------------------------------------

public interface IObjectPass<M : IMaterial>
{
    associatedtype Output;

    /// The view-projection objects are drawn with: usually the camera's
    /// (`object.viewProj`), but a pass can draw from elsewhere, e.g. a light.
    float4x4 viewProj(ObjectData object);

    Output shade(MaterialInput input, M material);
}

public interface IFullscreenPass
{
    associatedtype Output;
    Output shade(float2 uv);
}

public struct ObjectData
{
    public float4x4 model;
    public float4x4 viewProj;
    public float    time;
}

public struct ObjectVertexOut
{
    public float4 position : SV_Position;
    public float2 uv;
    public float3 normal;
    public float3 worldPos;
    public float  time;
}

public struct FullscreenVertexOut
{
    public float4 position : SV_Position;
    public float2 uv;
}
