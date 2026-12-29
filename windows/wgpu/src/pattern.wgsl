struct Vertex {
    @builtin(position) position: vec4f,
    @location(0) @interpolate(flat) frame: u32,
}

@vertex
fn vertex(@builtin(vertex_index) i: u32, @builtin(instance_index) frame: u32) -> Vertex {
    let points = array(vec2f(-1, -1), vec2f(3, -1), vec2f(-1, 3));
    return Vertex(vec4f(points[i], 0, 1), frame);
}

@fragment
fn fragment(v: Vertex) -> @location(0) vec4u {
    let n = v.frame ^ u32(v.position.x) ^ (u32(v.position.y) << 8u);
    return vec4u(n, n >> 8u, n >> 16u, n >> 24u) & vec4u(255u);
}
