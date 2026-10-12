module engine;

__include entrypoints;

// ---------------------------------------------------------------------------
// Framebuffers
//
// A framebuffer is a user struct generic over its access mode, whose fields
// are Targets:
//
//     struct GBuffer<A : IAccess> { Target<A, RGBA8> albedo; Target<A, RGBA16F> normal; Target<A, RGBA16F> position; }
//
// GBuffer<Read> as a pass field means the pass samples it; GBuffer<Write> as a
// pass's Framebuffer means the pass renders into it. The engine derives pass order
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

public struct FragmentContext
{
    public float time;
    public float4 fragCoord;
    public bool frontFace;
}

// Vertex and Fragment RAW inputs

public struct VertexStageIn
{
    public float3 position : POSITION;
    public float3 normal : NORMAL;
    public float2 uv : TEXCOORD0;
}

public struct FragmentStageIn
{
    public float4 fragCoord : SV_Position;
    public bool frontFace : SV_IsFrontFace;
}

// Vertex Data (cross-stage varyings)

public interface IObjectVertexData {
    __init(VertexStageIn in, ObjectData object, float4x4 viewProj);
}

public struct StandardObjectPassVertexData : IObjectVertexData
{
    public float4 position : SV_Position;
    public float2 uv;
    public float3 normal;
    public float3 worldPos;

    public __init(VertexStageIn in, ObjectData object, float4x4 viewProj) {
        float4 world = mul(object.model, float4(in.position, 1));
        position = mul(viewProj, world);
        worldPos = world.xyz;
        normal = mul((float3x3)object.model, in.normal);
        uv = in.uv;
    }
}

public struct FullscreenPassVertexData
{
    public float4 position : SV_Position;
    public float2 uv;
}

//===========
// Pass definitions
//===========

// How the entry points call a pass. The pass families below fill this in
// through extensions in entrypoints.slang, so user passes never write it.
public interface IRenderPass
{
    associatedtype VertexIn;    // what the vertex stage reads
    associatedtype VertexData;  // varyings
    associatedtype Framebuffer;
    VertexData vert(VertexIn vin);
    Framebuffer frag(VertexData v, FragmentStageIn fin);
}

//===========
// Capabilities: what a pass accepts from the draw. Each one names its type
// and requires the field that holds it; Slang gives every such buffer its own
// binding, and the engine fills it per draw.
//===========

// The pass draws objects: the draw binds each object's data.
public interface IAcceptsObject
{
    property ConstantBuffer<ObjectData> object { get; }
}

// The pass draws objects that carry a material of this type.
public interface IAcceptsMaterial
{
    associatedtype Material : IMaterial;
    property ConstantBuffer<Material> material { get; }
}

public interface IObjectPass : IRenderPass, IAcceptsObject, IAcceptsMaterial
{
    associatedtype ObjectVertex : IObjectVertexData;

    // TODO: move the ability to override viewProj somewhere else where
    // it makes more sense
    float4x4 viewProj(ObjectData object);
    Framebuffer shade(ObjectVertex vertex, FragmentContext ctx, Material material);
}

public interface IFullscreenPass : IRenderPass
{
    Framebuffer shade(float2 uv);
}

public struct ObjectData
{
    public float4x4 model;
    public float4x4 viewProj;
    public float time;
}

