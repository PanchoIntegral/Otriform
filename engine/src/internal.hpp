#pragma once
#include "otriform.h"
#include <Standard_Failure.hxx>
#include <TopoDS_Shape.hxx>
#include <TopTools_ShapeMapHasher.hxx>
#include <cstdio>
#include <optional>
#include <stdexcept>
#include <vector>
#include <BRepBuilderAPI_MakeShape.hxx>
#include <BRepPrim_OneAxis.hxx>
#include <NCollection_IndexedDataMap.hxx>
#include <NCollection_IndexedMap.hxx>
#include <TopoDS_Face.hxx>
#include <TopoDS_Wire.hxx>
#include <gp_Dir.hxx>
#include <gp_Pnt.hxx>

struct FXShape {
    TopoDS_Shape shape;
    bool assembly = false;
    std::vector<FXOrigin> origins;
    mutable std::vector<FXEdgeTopology> edges = {}; // Filled by the first fx_edge_topology.
    mutable std::optional<FXMeasure> size = {}; // Filled by checked or by the first measured.
    // Made from a profile or a path with splines, directly or through an input. Only these are integrated and meshed
    // differently, so that every other body measures and looks as it always did.
    bool spline = false;
};

namespace otriform {
using ShapeMap = NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher>;

// Origins of each face while an operation runs, in terms of its inputs. Faces compare with IsSame, location included.
using Faces = NCollection_IndexedDataMap<TopoDS_Shape, std::vector<FXOrigin>, TopTools_ShapeMapHasher>;

// Roles of FX_NEW faces, unique within one operation. A tool face that a cut splits gives its role to every piece.
//   fx_box                       1 z min, 2 z max, 3 x min, 4 x max, 5 y min, 6 y max
//   fx_cylinder, fx_hole         Start, End, Wall. Only the wall of a hole tool reaches the body
//   fx_extrude, fx_ellipse, fx_extrude_polygon, fx_revolve, fx_relief
//                                Start, End, Side + index of the point where the side begins, Hole + index of the opening
//   fx_*_region                  Start, End, Side + index of the point among all loops in the order given, Hole + index of the bore
//   fx_press                     Start, End. Its sides are generated from the pressed face and each neighbour
//   fx_gear                      Start, End, Side + 6 * tooth + (0 root line, 1 flank, 2 tip, 3 flank, 4 root line, 5 root), Hole
//   fx_loft                      Start, End, Side + 128 * side of the first profile + side of the last one
//   fx_sweep, _curve, 3          Start, End, Side + segment of the path
//   fx_countersink               the hole, then the cone with Second added
//   fx_thread                    the stock, then the groove: Second + Start, Second + End, Side + 4 * turn + (0 lower flank, 1 outside the stock, 2 upper flank, 3 root)
//   fx_bearing                   per race (0 inner, 10 outer): Start, End, Wall outside, Second + Wall bore, 7 track. Side + index of the ball
//   fx_import                    number of the face when it was read
enum Role : uint32_t { Unknown = 0, Start = 1, End = 2, Wall = 3, Second = 3, Side = 100, Hole = 100000 };

template<class Function>
auto guarded(FXError *error, Function action) noexcept -> decltype(action()) {
    if (error) *error = {};
    const auto report = [error](const char *message) {
        if (error) std::snprintf(error->message, sizeof(error->message), "%s",
                                 message ? message : "Error de geometría");
    };
    try { return action(); }
    catch (const Standard_Failure &failure) { report(failure.what()); }
    catch (const std::exception &failure) { report(failure.what()); }
    catch (...) { report("Error inesperado de geometría"); }
    return {};
}

void dimension(double value);
void coordinate(double value);
const TopoDS_Shape &shapeOf(const FXShape *handle);
FXMeasure measure(const TopoDS_Shape &shape, bool spline);
const FXMeasure &measured(const FXShape &shape);
FXShape *checked(TopoDS_Shape shape, const Faces &faces, bool assembly = false, bool spline = false);
/// A copy with the same numbers, for the algorithms of Open CASCADE that write tolerances, curves or triangles into what they receive.
/// The geometry is copied too: some fillets and chamfers add knots to the surfaces they receive. SetNonDestructive would avoid some copies, but it changes the numbers of some intersections.
FXShape detached(const FXShape *handle);
FXShape *cut(const FXShape &base, const TopoDS_Shape &tool, const Faces &faces);
gp_Dir normal(int plane);
gp_Pnt point(int plane, double u, double v, double d = 0);
TopoDS_Face polygonFace(int plane, const FXPoint *points, size_t count, const FXBore *bores, size_t holes);
/// One validated region, its wires in the order given: first the loops and then the bores.
TopoDS_Face regionFace(int plane, const FXLoop *loops, size_t count, const FXBore *bores, size_t holes);
TopoDS_Wire profileWire(int plane, const FXLoop &loop, bool closed, bool exact = false);
TopoDS_Wire pathWire(const FXPath3 *path);
bool splined(const FXLoop *loops, size_t count);
FXShape *prism(const TopoDS_Face &face, int plane, double height, const std::vector<uint32_t> &sides = {}, size_t loops = 1, bool spline = false);
void triangulate(const TopoDS_Shape &shape, double deflection, bool spline);

void name(Faces &faces, const TopoDS_Shape &face, const FXOrigin &origin); // Ignores what is not a face.
void join(Faces &faces, const Faces &others);
void nameRole(Faces &faces, const TopoDS_Shape &face, uint32_t role);
void nameRound(Faces &faces, BRepPrim_OneAxis &solid, uint32_t shift = 0);
/// Faces of an input by number.
Faces numbered(const TopoDS_Shape &shape, uint32_t input, uint32_t kind = FX_KEPT);
/// Origins already recorded in an intermediate result.
Faces recorded(const FXShape &shape);
/// Carries origins through an algorithm that keeps, splits, merges or deletes faces.
Faces followed(const Faces &before, BRepBuilderAPI_MakeShape &maker);
/// Faces made from the faces, edges and vertices of `part` come from the faces of `body` around them.
void nameGenerated(Faces &faces, BRepBuilderAPI_MakeShape &maker, const TopoDS_Shape &part, const TopoDS_Shape &body, const Faces &before);
/// Roles of BRepSweep_Prism or BRepSweep_Revol: the Generated of a full revolution omits its flat faces.
/// The first `loops` wires are contours: their edges are sides, numbered through all of them. The rest are openings.
/// `sides` replaces that number.
template<class Sweep>
Faces swept(Sweep sweep, const TopoDS_Shape &profile, const std::vector<uint32_t> &sides = {}, size_t loops = 1);
/// Side + stride * i + j for the face made by both edge i of `a` and edge j of `b`.
void nameGrid(Faces &faces, BRepBuilderAPI_MakeShape &maker, const TopoDS_Wire &a, const TopoDS_Wire &b, uint32_t stride);
std::vector<FXOrigin> origins(const TopoDS_Shape &shape, const Faces &faces);
/// The wall of a rib alone, placed on `axes` and named, before it meets the body: a pattern can repeat it.
TopoDS_Shape ribTool(const FXLoop &path, const gp_Ax3 &axes, double thickness, int side, bool reversed,
                     double height, Faces &faces);
} // namespace otriform
