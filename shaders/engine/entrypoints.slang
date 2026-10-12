implementing engine;

// One entry-point pair for every pass. Each specialization (e.g.
// vert<GBufferPass<CheckerMaterial>>) is one GL program.

[shader("vertex")]
public P.VertexData vert<P : IRenderPass>(P.VertexIn vin, ConstantBuffer<P> pass, uniform P.Resources resources)
{
    return pass.vert(vin, resources);
}

[shader("fragment")]
public P.Framebuffer frag<P : IRenderPass>(P.VertexData v, FragmentStageIn fin, ConstantBuffer<P> pass,
                                           uniform P.Resources resources)
{
    return pass.frag(v, fin, resources);
}

//=== Object passes: a mesh, per-object data and the pass's material

public struct ObjectResources<M : IMaterial>
{
    public ConstantBuffer<ObjectData> object;
    public ConstantBuffer<M> material;
}

public extension<T : IObjectPass> T
{
    public typealias VertexIn = VertexStageIn;
    public typealias VertexData = T.ObjectVertex;
    public typealias Resources = ObjectResources<T.Material>;

    // Default: the vertex data builds itself with the pass's viewProj
    public T.ObjectVertex vert(VertexStageIn vin, ObjectResources<T.Material> r)
    {
        return T.ObjectVertex(vin, r.object, viewProj(r.object));
    }

    public T.Framebuffer frag(T.ObjectVertex v, FragmentStageIn fin, ObjectResources<T.Material> r)
    {
        FragmentContext ctx = { r.object.time, fin.fragCoord, fin.frontFace };
        return shade(v, ctx, r.material);
    }
}

//=== Fullscreen passes: a fullscreen triangle, nothing bound besides the pass

public struct FullscreenVertexIn
{
    public float2 position : POSITION;
}

public struct NoResources {}

public extension<T : IFullscreenPass> T
{
    public typealias VertexIn = FullscreenVertexIn;
    public typealias VertexData = FullscreenPassVertexData;
    public typealias Resources = NoResources;

    public FullscreenPassVertexData vert(FullscreenVertexIn vin, NoResources r)
    {
        FullscreenPassVertexData o;
        o.position = float4(vin.position, 0, 1);
        o.uv = vin.position * 0.5 + 0.5;
        return o;
    }

    public T.Framebuffer frag(FullscreenPassVertexData v, FragmentStageIn fin, NoResources r)
    {
        return shade(v.uv);
    }
}
