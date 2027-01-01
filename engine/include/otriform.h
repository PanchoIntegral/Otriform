#ifndef OTRIFORM_H
#define OTRIFORM_H
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct FXShape FXShape;
typedef struct { double x,y,z; } FXVector;
typedef struct { char message[512]; } FXError;
typedef struct { double min[3], max[3], volume, center[3]; } FXMeasure;
typedef struct { float x, y, z; uint32_t face; } FXVertex;
typedef struct { FXVertex *vertices; size_t count; FXVertex *lines; size_t lineCount;
    // End offsets in the triangle and line buffers for the two bearing races.
    size_t innerEnd, outerEnd, innerLineEnd, outerLineEnd;
} FXMesh;
// Triangle vertices use zero-based face IDs. Line vertices carry one-based edge IDs in face.
// Detail selectors are one-based. Zero means no selector (both zero = all edges).
FXShape *fx_edges(const FXShape *base, uint32_t face, uint32_t edge, int chamfer, double size, FXError *error);
FXShape *fx_shell(const FXShape *base, uint32_t face, double thickness, FXError *error);
// One open straight or circular edge. The radius goes linearly with the length, from startRadius at startVertex.
FXShape *fx_fillet_linear(const FXShape *base, uint32_t edge, uint32_t startVertex,
                          double startRadius, double endRadius, FXError *error);
// distance is measured on face, one of the two faces of edge; other on the second one.
FXShape *fx_chamfer_distances(const FXShape *base, uint32_t edge, uint32_t face,
                              double distance, double other, FXError *error);
// Tilts the side faces about the planar face neutral. Positive degrees remove material going from neutral into the body.
// All faces take the draft together or none does.
FXShape *fx_draft_faces(const FXShape *base, uint32_t neutral, const uint32_t *faces, size_t count,
                        double degrees, FXError *error);
// Whether the body was made with splines, directly or through an input or an import. fx_shell refuses those.
int fx_has_splines(const FXShape *shape);

// Returned shapes and mesh buffers are owned by the caller. Calls on a shape
// must be serialized. Errors are written to a caller-owned output parameter.
FXShape *fx_box(double x, double y, double z, FXError *error);
FXShape *fx_cylinder(double radius, double height, FXError *error);
typedef struct { double u, v, bulge; } FXPoint; // bulge = tan(signed arc angle / 4)
typedef struct { double u,v,radius; } FXBore;
int fx_validate_path(int plane, const FXPoint *path, size_t count, FXError *error);
FXShape *fx_press(const FXShape *base, uint32_t face, double distance, FXError *error);
FXShape *fx_loft(int plane, const FXPoint *a, size_t na, const FXPoint *b, size_t nb, double height, FXError *error);
FXShape *fx_sweep(int plane, const FXPoint *path, size_t count, double radius, FXError *error);
FXShape *fx_bearing(double bore, double outer, double width, double ball, int count, FXError *error);
FXShape *fx_gear(int teeth, double module, double thickness, double bore, FXError *error);
FXShape *fx_thread(double diameter, double pitch, double height, FXError *error);
int fx_overlap(const FXShape *a, const FXShape *b, double *volume, FXError *error);
FXShape *fx_ellipse(int plane, double u, double v, double ru, double rv, double height, FXError *error);
typedef struct { FXVector origin,u,v; } FXFrame;
int fx_frame(const FXShape *base, uint32_t face, FXFrame *frame, FXError *error);
FXShape *fx_relief(const FXShape *base, uint32_t face, const FXPoint *points, size_t count, const FXBore *bores, size_t holes, double depth, int subtract, FXError *error);
FXShape *fx_revolve(int plane, const FXPoint *points, size_t count, const FXBore *bores, size_t holes, double degrees, FXError *error);
FXShape *fx_mirror(const FXShape *base, int plane, double offset, FXError *error);
int fx_validate_polygon(int plane, const FXPoint *points, size_t count, const FXBore *bores, size_t holes, FXError *error);
FXShape *fx_extrude_polygon(int plane, const FXPoint *points, size_t count, const FXBore *bores, size_t holes, double height, FXError *error);
FXShape *fx_extrude(int plane, int circle, double u, double v,
                    double width, double length, double height, FXError *error);
FXShape *fx_transform(const FXShape *base, double x, double y, double z, int axis, double degrees, FXError *error);
FXShape *fx_fuse(const FXShape *base, const FXShape *tool, FXError *error);
FXShape *fx_common(const FXShape *base, const FXShape *tool, FXError *error);
FXShape *fx_cut(const FXShape *base, const FXShape *tool, FXError *error);
FXShape *fx_countersink(const FXShape *base, double u, double v, double diameter, double outer, int axis, FXError *error);
FXShape *fx_hole(const FXShape *base, double u, double v, double diameter, int axis, FXError *error);
// Writes each placed solid as <index>.brep in a private empty directory.
int fx_split_step(const char *path, const char *folder, FXError *error);
FXShape *fx_import(const char *path, int brep, FXError *error);
int fx_export(const FXShape *shape, const char *path, int format, double deflection, FXError *error);
typedef struct { double x1, y1, x2, y2; int hidden; } FXLine;
typedef struct { double x, y, radius; } FXCircle;
typedef struct { FXLine *lines; size_t count; FXCircle *circles; size_t circleCount; } FXDrawing;
// 0 top, 1 front, 2 right, 3 XZ section at y (absolute mm).
int fx_drawing(const FXShape *shape, int view, double y, FXDrawing *out, FXError *error);
void fx_free_drawing(FXDrawing *out);
int fx_measure(const FXShape *shape, FXMeasure *result, FXError *error);
int fx_mesh(const FXShape *shape, double deflection, FXMesh *result, FXError *error);
void fx_free_shape(FXShape *shape);
void fx_free_mesh(FXMesh result);

// Where the faces of a shape come from. Every function that returns an FXShape records it.
// Faces are one-based in TopExp_Explorer order, like the detail selectors above. Edges follow TopExp::MapShapes.
enum {
    FX_KEPT = 0,      // The same face, whole or trimmed, moved or reflected. `source` is its number in `input`.
    FX_GENERATED = 1, // A new face made out of others: a fillet between two faces, the inner wall of a shell.
    FX_NEW = 2        // Made by the operation. `input` is 0 and `source` is a role that does not depend on the dimensions.
};
typedef struct {
    uint32_t face;   // In this shape.
    uint32_t input;  // 1 base, 2 tool, 0 none.
    uint32_t source; // Face of that input, or role.
    uint32_t kind;
} FXOrigin;
// Sorted by face. A face has several rows when it merges or is generated from several faces, and never none.
// An input face without rows is gone. The buffer belongs to the shape and lives as long as it does.
int fx_origins(const FXShape *shape, const FXOrigin **rows, size_t *count, FXError *error);

// Row i describes edge i + 1. A seam has the same face twice. Vertices are one-based and 0 where there is none.
typedef struct { uint32_t faces[2], vertices[2]; } FXEdgeTopology;
int fx_edge_topology(const FXShape *shape, const FXEdgeTopology **rows, size_t *count, FXError *error);
// Where a vertex of fx_edge_topology is.
int fx_vertex_point(const FXShape *shape, uint32_t vertex, FXVector *point, FXError *error);

// Several contours (phase 28). A loop is closed and uses 3 to 128 points; bulge works as in a polygon.
// A B-spline that replaces the side starting at points[side]. Its first and last poles are the ends of that side
// (bulge is ignored in poles and must be 0 in the replaced point). knots are increasing, with their multiplicities.
typedef struct { size_t side; const FXPoint *poles; size_t poleCount; const double *knots; const int *mults; size_t knotCount; int degree; } FXSpline;
// With splines a loop may have only 2 points (or 1, when its only side is a spline that returns to it).
typedef struct { const FXPoint *points; size_t count; const FXSpline *splines; size_t splineCount; } FXLoop;
// For every loop and then every bore, the index in that same numbering of the smallest one that contains it, or -1.
// parents has count + holes entries. Rejects self-intersections and boundaries that cross, touch or coincide.
int fx_regions(int plane, const FXLoop *loops, size_t count, const FXBore *bores, size_t holes, int *parents, FXError *error);
// One region: loops[0] is the boundary and the other loops and the bores are its holes.
// With count 0, bores[0] is the boundary. Side roles number the points of all loops in the order given;
// A wall along an open path drawn in the frame of the planar face (fx_frame), joined to the body. side 1 puts the
// thickness to the left of the path, -1 to the right and 0 centres it. It grows out of the face, or into it when
// reversed. height 0 grows until the whole section meets the body.
FXShape *fx_rib(const FXShape *base, uint32_t face, const FXLoop *path, double thickness, int side, int reversed,
                double height, FXError *error);
// The solid a hole, a relief or a rib takes out of or adds to `base`, alone, so that it can be repeated.
FXShape *fx_hole_tool(const FXShape *base, double u, double v, double diameter, int axis, FXError *error);
FXShape *fx_relief_tool(const FXShape *base, uint32_t face, const FXLoop *loops, size_t count, const FXBore *bores, size_t holes,
                        double depth, int subtract, FXError *error);
// height 0 gives a wall longer than the body, for fx_up_to.
FXShape *fx_rib_tool(const FXShape *base, uint32_t face, const FXLoop *path, double thickness, int side, int reversed,
                     double height, FXError *error);
// What is left of `tool` outside `base` and starts on the plane through `origin`, growing along `way`.
FXShape *fx_up_to(const FXShape *tool, const FXShape *base, FXVector origin, FXVector way, FXError *error);
// A rigid motion or a reflection, as the three rows of a 3 x 4 matrix.
FXShape *fx_move(const FXShape *shape, const double *matrix, FXError *error);
// The motions that take the start of an open or closed path to `count` places equally spaced along it, as 12 values each.
// follow turns with the path from its starting direction; otherwise only the position changes.
int fx_path_motions(int plane, const FXLoop *path, int closed, int count, int reversed, int follow, double *out, FXError *error);
// bores keep their own hole roles.
int fx_validate_region(int plane, const FXLoop *loops, size_t count, const FXBore *bores, size_t holes, FXError *error);
FXShape *fx_extrude_region(int plane, const FXLoop *loops, size_t count, const FXBore *bores, size_t holes, double height, FXError *error);
FXShape *fx_revolve_region(int plane, const FXLoop *loops, size_t count, const FXBore *bores, size_t holes, double degrees, FXError *error);
FXShape *fx_relief_region(const FXShape *base, uint32_t face, const FXLoop *loops, size_t count, const FXBore *bores, size_t holes, double depth, int subtract, FXError *error);

// Orthogonal projection on a sketch plane (phase 28). Chain i is points[start ..< start+count] with bulge as in a polygon;
// a closed chain does not repeat its first point, and an edge seen end-on is a chain of one point.
typedef struct { size_t start, count; int closed; } FXChain;
// Which edge of the shape (one-based) a point or a circle comes from, so that it can be told apart whatever order they come in.
// `item` is a point, or the number of points plus a circle. A point has one row for each way an edge touches it:
// its side arrives there or leaves from there, going around as the face does, or it only reaches it (a circle, or an end of
// something seen edge-on). An arc always comes as two halves, so how much it turns never changes the count.
enum { FX_ARRIVES = 0, FX_LEAVES = 1, FX_REACHES = 2 };
typedef struct { uint32_t item, edge, role; } FXSource;
typedef struct { FXPoint *points; FXChain *chains; size_t chainCount; FXBore *circles; size_t circleCount;
    FXSource *sources; size_t sourceCount; } FXProjection;
// edge != 0 projects that edge, going as around `face` when that is not 0; otherwise the whole boundary of face (both one-based).
// frame is the plane of a face sketch
// as given by fx_frame; NULL means the principal plane `plane`. A curve that cannot be kept exact is an error that says so.
int fx_project(const FXShape *shape, uint32_t face, uint32_t edge, int plane, const FXFrame *frame, FXProjection *out, FXError *error);
void fx_free_projection(FXProjection result);

// Circular sweep along an open path that may have splines; path->count points, count - 1 sides.
int fx_validate_curve_path(int plane, const FXLoop *path, FXError *error);
FXShape *fx_sweep_curve(int plane, const FXLoop *path, double radius, FXError *error);

// Circular sweep along an open path in space (phase 28): 2 to 128 points, each side straight unless a spline replaces it.
// FXSpline3 is FXSpline with poles in space.
typedef struct { size_t side; const FXVector *poles; size_t poleCount; const double *knots; const int *mults; size_t knotCount; int degree; } FXSpline3;
typedef struct { const FXVector *points; size_t count; const FXSpline3 *splines; size_t splineCount; } FXPath3;
int fx_validate_path3(const FXPath3 *path, FXError *error);
FXShape *fx_sweep3(const FXPath3 *path, double radius, FXError *error);

// Phase 29: a closed section in its plane, a contour or else a circle. start is the vertex where it begins, or -1.
typedef struct { FXFrame frame; FXLoop loop; FXBore circle; int round, start, reversed; } FXSection;
// An open path: in a principal plane (flat) or in space.
typedef struct { int plane; const FXLoop *flat; const FXPath3 *space; } FXRoute;
// The section is moved so that its centre is at the start of the path, where its plane must be normal to it.
FXShape *fx_profile_sweep(const FXSection *section, const FXRoute *path, FXError *error);
// Without guides, a surface through all the sections. With guides, patches that contain them.
FXShape *fx_guided_loft(const FXSection *sections, size_t count, const FXRoute *guides, size_t lines, FXError *error);
int fx_path3_motions(const FXPath3 *path, int count, int reversed, int follow, double *out, FXError *error);

// Open NURBS surface. A separate type on purpose: it has no volume and cannot reach
// fx_measure, fx_export or boolean operations. Release with fx_free_surface.
typedef struct FXSurface FXSurface;
// Control points by rows, rows * columns entries. Each side takes 2 to 16.
FXSurface *fx_surface(const FXVector *points, size_t rows, size_t columns, FXError *error);
int fx_surface_mesh(const FXSurface *surface, double deflection, FXMesh *result, FXError *error); // fx_free_mesh
void fx_free_surface(FXSurface *surface);

#ifdef __cplusplus
}
#endif
#endif
