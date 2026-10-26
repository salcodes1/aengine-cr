implementing engine;

// One entry-point pair for every pass. Each specialization (e.g.
// vert<GBufferPass<CheckerMaterial>>) is one GL program. What's bound is the
// pass (its own data, the targets it reads, its material) and the engine's
// global data.

[shader("vertex")]
public P.VertexData vert<P : IRenderPass>(P.VertexIn vin, ConstantBuffer<P> pass)
{
    return pass.vert(vin);
}

[shader("fragment")]
public P.Output frag<P : IRenderPass>(P.VertexData v, FragmentStageIn fin, ConstantBuffer<P> pass)
{
    return pass.frag(v, fin);
}

//=== Object passes: a mesh, drawn with its object data and material

public extension<T : IObjectPass> T
{
    public typealias VertexIn = ObjectVertexIn;
    public typealias VertexData = ObjectVertex;

    public ObjectVertex vert(ObjectVertexIn vin)
    {
        return ObjectVertex(vin, object, view);
    }

    public T.Output frag(ObjectVertex v, FragmentStageIn fin)
    {
        Surface s = { v, fin.fragCoord, fin.frontFace };
        return shade(s);
    }
}

//=== Fullscreen passes: a fullscreen triangle, nothing bound besides the pass

public extension<T : IFullscreenPass> T
{
    public typealias VertexIn = FullscreenVertexIn;
    public typealias VertexData = FullscreenVertex;

    public FullscreenVertex vert(FullscreenVertexIn vin)
    {
        FullscreenVertex o;
        o.position = float4(vin.position, 0, 1);
        o.uv = vin.position * 0.5 + 0.5;
        return o;
    }

    public T.Output frag(FullscreenVertex v, FragmentStageIn fin)
    {
        return shade(v.uv);
    }
}
