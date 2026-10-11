implementing engine;

[shader("vertex")]
public ObjectVertexOut objectVert<M : IMaterial, P : IObjectPass<M>>(float3 position : POSITION, float3 normal : NORMAL,
                                                                    float2 uv : TEXCOORD0,
                                                                    [[vk::binding(0)]] ConstantBuffer<ObjectData> object,
                                                                    [[vk::binding(1)]] ConstantBuffer<P> pass)
{
    ObjectVertexOut o;
    float4 world = mul(object.model, float4(position, 1));
    o.position = mul(pass.viewProj(object), world);
    o.worldPos = world.xyz;
    o.normal   = mul((float3x3)object.model, normal);
    o.uv       = uv;
    o.time     = object.time;
    return o;
}

[shader("fragment")]
public P.Output objectFrag<M : IMaterial, P : IObjectPass<M>>(ObjectVertexOut v,
                                                             [[vk::binding(1)]] ConstantBuffer<P> pass,
                                                             [[vk::binding(2)]] ConstantBuffer<M> material)
{
    MaterialInput input = { v.uv, normalize(v.normal), v.worldPos, v.time, v.position };
    return pass.shade(input, material);
}

[shader("vertex")]
public FullscreenVertexOut fullscreenVert(float2 position : POSITION)
{
    FullscreenVertexOut o;
    o.position = float4(position, 0, 1);
    o.uv       = position * 0.5 + 0.5;
    return o;
}

[shader("fragment")]
public P.Output fullscreenFrag<P : IFullscreenPass>(FullscreenVertexOut v, ConstantBuffer<P> pass)
{
    return pass.shade(v.uv);
}
