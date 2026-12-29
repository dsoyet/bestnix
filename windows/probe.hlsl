float4 vs(uint id : SV_VertexID) : SV_Position {
    float2 p[4] = {float2(-.5, -.5), float2(-.5, .5), float2(.5, -.5), float2(.5, .5)};
    return float4(p[id], 0, 1);
}

float4 ps() : SV_Target { return float4(1, 0, 0, 1); }
