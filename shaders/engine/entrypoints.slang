implementing engine;

// One entry-point pair for every pass. Each specialization (e.g.
// vert<GBufferPass<CheckerMaterial>>) is one GL program. Everything bound
// lives in the pass: its own data, the framebuffers it reads, and the
// buffers of its capabilities.

[shader("vertex")]
public P.VertexData vert<P : IRenderPass>(P.VertexIn vin, ConstantBuffer<P> pass)
{
    return pass.vert(vin);
}

[shader("fragment")]
public P.Framebuffer frag<P : IRenderPass>(P.VertexData v, FragmentStageIn fin, ConstantBuffer<P> pass)
{
    return pass.frag(v, fin);
}

//=== Object passes: a mesh, drawn with its object data and material

public extension<T : IObjectPass> T
{
    public typealias VertexIn = VertexStageIn;
    public typealias VertexData = T.ObjectVertex;

    // Default: the vertex data builds itself with the pass's viewProj
    public T.ObjectVertex vert(VertexStageIn vin)
    {
        return T.ObjectVertex(vin, object, viewProj(object));
    }

    public T.Framebuffer frag(T.ObjectVertex v, FragmentStageIn fin)
    {
        FragmentContext ctx = { object.time, fin.fragCoord, fin.frontFace };
        return shade(v, ctx, material);
    }
}

//=== Fullscreen passes: a fullscreen triangle, nothing bound besides the pass

public struct FullscreenVertexIn
{
    public float2 position : POSITION;
}

public extension<T : IFullscreenPass> T
{
    public typealias VertexIn = FullscreenVertexIn;
    public typealias VertexData = FullscreenPassVertexData;

    public FullscreenPassVertexData vert(FullscreenVertexIn vin)
    {
        FullscreenPassVertexData o;
        o.position = float4(vin.position, 0, 1);
        o.uv = vin.position * 0.5 + 0.5;
        return o;
    }

    public T.Framebuffer frag(FullscreenPassVertexData v, FragmentStageIn fin)
    {
        return shade(v.uv);
    }
}
