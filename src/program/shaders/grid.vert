#version 460 core

// Covers the viewport with one triangle generated from gl_VertexID, drawn as
// three vertices without attributes. Texture coordinates span [0, 1] across the
// viewport with t = 0 at the top, so the grid's first row appears at the top.

out vec2 fragTexCoord;

void main()
{
    // (0, 0), (2, 0), (0, 2): the clip-space square is the triangle's lower left quarter.
    vec2 corner = vec2((gl_VertexID << 1) & 2, gl_VertexID & 2);

    fragTexCoord = vec2(corner.x, 1.0 - corner.y);
    gl_Position = vec4(2.0 * corner - 1.0, 0.0, 1.0);
}
