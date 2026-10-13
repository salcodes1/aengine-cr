module engine;

__include entrypoints;

// ---------------------------------------------------------------------------
// Framebuffers
//
// A framebuffer is a user struct generic over its access mode, whose fields
// are targets of some format:
//
//     struct GBuffer<A : IAccess> { RGBA8<A> albedo; RGBA16F<A> normal; RGBA16F<A> position; }
//
// GBuffer<Read> as a pass field is a slot the pass samples
// (gbuffer.albedo.sample(uv)); GBuffer<Write> as a pass's Framebuffer is what
// it renders into (o.albedo = { color }). Which framebuffer instance fills a
// slot is decided by the engine.
// ---------------------------------------------------------------------------

public interface IAccess { associatedtype Texel; }
public struct Read  : IAccess { public typealias Texel = Sampler2D<float4>; }
public struct Write : IAccess { public typealias Texel = float4; }

// A target: one attachment of a framebuffer, in some format.
public interface ITarget<A : IAccess>
{
    property A.Texel texel { get; }
}
public struct RGBA8<A : IAccess>   : ITarget<A> { public A.Texel texel; }
public struct RGBA16F<A : IAccess> : ITarget<A> { public A.Texel texel; }
public struct RGB10A2<A : IAccess> : ITarget<A> { public A.Texel texel; }
public struct R32F<A : IAccess>    : ITarget<A> { public A.Texel texel; }

public extension<T : ITarget<Read>> T
{
    public float4 sample(float2 uv) { return texel.Sample(uv); }

    public float2 size()
    {
        float w, h;
        texel.GetDimensions(w, h);
        return float2(w, h);
    }
}

public struct Screen<A : IAccess>
{
    public RGBA8<A> color;
}

// ---------------------------------------------------------------------------
// Options: fixed-function state a pass (or framebuffer) is written for,
// declared with attributes. Absent attributes mean the engine's defaults.
// ---------------------------------------------------------------------------

public enum BlendMode { Opaque, AlphaOver, Additive }
public enum CompareOp { Never, Less, Equal, LessEqual, Greater, NotEqual, GreaterEqual, Always }
public enum CullMode { None, Back, Front }

[__AttributeUsage(_AttributeTargets.Struct)]
public struct BlendAttribute { BlendMode mode; }

[__AttributeUsage(_AttributeTargets.Struct)]
public struct DepthAttribute { CompareOp test; bool write; }

[__AttributeUsage(_AttributeTargets.Struct)]
public struct CullAttribute { CullMode mode; }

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

