module engine;

__include entrypoints;

// ---------------------------------------------------------------------------
// Targets
//
// A pass declares what it renders as its own Output struct, one float4 per
// target. A target's name is its identity across the pipeline: a pass reads
// it through a Sampler2D field of the same name. The format is an attribute
// on the output field (RGBA8 when absent). `screen` is the window.
// ---------------------------------------------------------------------------

[__AttributeUsage(_AttributeTargets.Var)] public struct RGBA16FAttribute {}
[__AttributeUsage(_AttributeTargets.Var)] public struct RGB10A2Attribute {}
[__AttributeUsage(_AttributeTargets.Var)] public struct R32FAttribute {}

public float2 size(Sampler2D t)
{
    float w, h;
    t.GetDimensions(w, h);
    return float2(w, h);
}

// ---------------------------------------------------------------------------
// Options: fixed-function state a pass is written for,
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

// ---------------------------------------------------------------------------
// Engine data, split by how often it changes. What the engine defines is
// global; what depends on the pass (its view, its material) is a pass field.
// ---------------------------------------------------------------------------

// Per frame: bound once.
public struct FrameData
{
    public float time;
}
public ConstantBuffer<FrameData> frame;

// Per object: bound for each draw of an object pass.
public struct ObjectData
{
    public float4x4 model;
}
public ConstantBuffer<ObjectData> object;

// Per view: where a pass renders from (the camera, or a light for shadows).
// A pass that needs one holds it as a field.
public struct ViewData
{
    public float4x4 viewProj;
    public float3 position;
}

// Vertex and Fragment RAW inputs

public struct ObjectVertexIn
{
    public float3 position : POSITION;
    public float3 normal : NORMAL;
    public float2 uv : TEXCOORD0;
}

public struct FullscreenVertexIn
{
    public float2 position : POSITION;
}

public struct FragmentStageIn
{
    public float4 fragCoord : SV_Position;
    public bool frontFace : SV_IsFrontFace;
}

// Vertex Data (cross-stage varyings)

public struct ObjectVertex
{
    public float4 position : SV_Position;
    public float2 uv;
    public float3 normal;
    public float3 worldPos;

    public __init(ObjectVertexIn in, ObjectData object, ViewData view) {
        float4 world = mul(object.model, float4(in.position, 1));
        position = mul(view.viewProj, world);
        worldPos = world.xyz;
        normal = mul((float3x3)object.model, in.normal);
        uv = in.uv;
    }
}

public struct FullscreenVertex
{
    public float4 position : SV_Position;
    public float2 uv;
}

// What a material sees of the fragment it shades.
public struct Surface
{
    public ObjectVertex vertex;
    public float4 fragCoord;
    public bool frontFace;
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
    associatedtype Output;
    VertexData vert(VertexIn vin);
    Output frag(VertexData v, FragmentStageIn fin);
}

public interface IMaterial {}

// Draws every object whose material is a Material, as seen from its view.
// The engine binds each object's material buffer per draw.
public interface IObjectPass : IRenderPass
{
    associatedtype Material : IMaterial;
    property ViewData view { get; }
    property ConstantBuffer<Material> material { get; }
    Output shade(Surface s);
}

public interface IFullscreenPass : IRenderPass
{
    Output shade(float2 uv);
}
