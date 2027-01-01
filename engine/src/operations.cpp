#include "internal.hpp"
#include <BRepOffsetAPI_DraftAngle.hxx>
#include <BRepAdaptor_Curve.hxx>
#include <BRepTools.hxx>
#include <BRepTools_WireExplorer.hxx>
#include <gp_Circ.hxx>
#include <BRepAlgoAPI_Cut.hxx>
#include <BRepAlgoAPI_Fuse.hxx>
#include <BRepAlgoAPI_Common.hxx>
#include <BRepBuilderAPI_Copy.hxx>
#include <BRepBuilderAPI_MakeFace.hxx>
#include <BRepBuilderAPI_Transform.hxx>
#include <numbers>
#include <BRepAdaptor_Surface.hxx>
#include <gp_Pln.hxx>
#include <gp_Pnt2d.hxx>
#include <NCollection_Array1.hxx>
#include <BRepGProp.hxx>
#include <BRepFilletAPI_MakeFillet.hxx>
#include <BRepFilletAPI_MakeChamfer.hxx>
#include <BRepOffsetAPI_MakeOffsetShape.hxx>
#include <BRepOffsetAPI_MakeThickSolid.hxx>
#include <BRepCheck_Analyzer.hxx>
#include <TopExp.hxx>
#include <BRepPrimAPI_MakeCylinder.hxx>
#include <BRepPrimAPI_MakeCone.hxx>
#include <BRepPrimAPI_MakeHalfSpace.hxx>
#include <BRepPrimAPI_MakePrism.hxx>
#include <BRep_Builder.hxx>
#include <BRep_Tool.hxx>
#include <BRepTools_Quilt.hxx>
#include <GProp_GProps.hxx>
#include <TopExp_Explorer.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Iterator.hxx>
#include <algorithm>
#include <cmath>
#include <memory>

using namespace otriform;

namespace otriform {
FXShape detached(const FXShape *handle) {
    return {BRepBuilderAPI_Copy(shapeOf(handle)).Shape(), handle->assembly, {}, {}, handle->size, handle->spline};
}

FXShape *cut(const FXShape &base, const TopoDS_Shape &tool, const Faces &faces) {
    BRepAlgoAPI_Cut operation(base.shape, tool);
    if (!operation.IsDone() || operation.HasErrors())
        throw std::runtime_error("Falló la resta de sólidos");
    std::unique_ptr<FXShape> result(checked(operation.Shape(), followed(faces, operation), false, base.spline));
    if (measured(base).volume - measured(*result).volume <= 1e-9)
        throw std::runtime_error("El corte no intersecta el cuerpo");
    return result.release();
}
} // namespace otriform

namespace  {
struct Traced { TopoDS_Shape shape; Faces faces; };

/// Both operands of a boolean operation, detached together: they keep the faces and edges that they share.
struct Pair {
    FXShape base;
    TopoDS_Shape tool;
    Pair(const FXShape *a, const FXShape *b) {
        BRep_Builder builder;
        TopoDS_Compound both;
        builder.MakeCompound(both);
        for (auto shape : {shapeOf(a), shapeOf(b)}) {
            const bool free = shape.Free();
            builder.Add(both, shape);
            shape.Free(free); // Add clears it in the input too.
        }
        const auto twin = BRepBuilderAPI_Copy(both).Shape();
        TopoDS_Iterator copies(twin);
        base.shape = copies.Value();
        base.size = a->size;
        base.spline = a->spline || b->spline;
        copies.Next();
        tool = copies.Value();
    }
    Faces faces() const {
        auto faces = numbered(base.shape, 1);
        join(faces, numbered(tool, 2));
        return faces;
    }
};

FXShape *fuse(const FXShape &base, const TopoDS_Shape &tool, const Faces &faces) {
    BRepAlgoAPI_Fuse op(base.shape, tool);
    if (!op.IsDone() || op.HasErrors()) throw std::runtime_error("Falló la unión");
    op.SimplifyResult();
    return checked(op.Shape(), followed(faces, op), false, base.spline);
}

TopoDS_Face selectedFace(const TopoDS_Shape &shape, uint32_t number) {
    uint32_t index = 0;
    for (TopExp_Explorer it(shape, TopAbs_FACE); it.More(); it.Next())
        if (++index == number) return TopoDS::Face(it.Current());
    throw std::runtime_error("La cara seleccionada no existe");
}

/// Orthogonal projection on a sketch plane: u,v are the coordinates of point() or of the face frame.
struct Projector {
    gp_Pnt origin;
    gp_Dir x, y, w; // w = x ^ y, opposite to normal(1) on the XZ plane.
    std::vector<FXPoint> points;
    std::vector<FXChain> chains;
    std::vector<FXBore> circles;
    std::vector<FXPoint> run; // Chain under construction; its last point has no segment yet.
    const ShapeMap &numbers;
    std::vector<std::vector<FXSource>> tags; // Of each point of `run`; `item` is set when the chain ends.
    std::vector<FXSource> sources;
    std::vector<uint32_t> circleEdges;

    FXSource tag(const TopoDS_Edge &edge, uint32_t role) const { return {0, static_cast<uint32_t>(numbers.FindIndex(edge)), role}; }

    FXPoint uv(const gp_Pnt &p) const {
        const gp_Vec d(origin, p);
        return {d.Dot(gp_Vec(x)), d.Dot(gp_Vec(y)), 0};
    }
    static bool same(const FXPoint &a, const FXPoint &b) { return std::hypot(a.u-b.u, a.v-b.v) < 1e-4; }
    void flush() {
        if (run.empty()) return;
        const bool closed = run.size() > 2 && same(run.front(), run.back());
        if (closed) {
            run.pop_back();
            tags.front().insert(tags.front().end(), tags.back().begin(), tags.back().end());
            tags.pop_back();
        }
        for (size_t i = 0; i < tags.size(); ++i)
            for (auto row : tags[i]) { row.item = static_cast<uint32_t>(points.size() + i); sources.push_back(row); }
        tags.clear();
        chains.push_back({points.size(), run.size(), closed});
        points.insert(points.end(), run.begin(), run.end());
        run.clear();
    }
    void segment(const FXPoint &a, const FXPoint &b, double bulge = 0) {
        if (!run.empty() && !same(run.back(), a)) flush();
        if (run.empty()) { run.push_back(a); tags.emplace_back(); }
        run.back().bulge = bulge;
        run.push_back({b.u, b.v, 0});
        tags.emplace_back();
    }
    void side(const FXPoint &a, const FXPoint &b, double bulge, const TopoDS_Edge &edge) {
        segment(a, b, bulge);
        tags[tags.size()-2].push_back(tag(edge, FX_LEAVES));
        tags.back().push_back(tag(edge, FX_ARRIVES));
    }
    static void supported(const BRepAdaptor_Curve &curve) {
        if (curve.GetType() == GeomAbs_Line || curve.GetType() == GeomAbs_Circle) return;
        throw std::runtime_error(curve.GetType() == GeomAbs_Ellipse
            ? "No se puede proyectar una elipse: el boceto solo admite rectas, círculos y arcos exactos"
            : "No se puede proyectar una curva libre (spline): el boceto solo admite rectas, círculos y arcos exactos");
    }
    /// Widens the two ends of the edge along t, a direction of the sketch plane.
    void extent(const TopoDS_Edge &edge, const gp_Vec &t, gp_Pnt &low, gp_Pnt &high) const {
        BRepAdaptor_Curve curve(edge);
        supported(curve);
        const double first = curve.FirstParameter(), last = curve.LastParameter();
        const auto add = [&](double at) {
            const auto p = curve.Value(at);
            if (gp_Vec(low, p).Dot(t) < 0) low = p;
            if (gp_Vec(high, p).Dot(t) > 0) high = p;
        };
        add(first); add(last);
        if (curve.GetType() != GeomAbs_Circle) return;
        const auto axes = curve.Circle().Position();
        const double turn = 2*std::numbers::pi;
        const double peak = std::atan2(t.Dot(gp_Vec(axes.YDirection())), t.Dot(gp_Vec(axes.XDirection())));
        for (double at : {peak, peak + std::numbers::pi}) {
            const double inside = first + std::fmod(std::fmod(at - first, turn) + turn, turn);
            if (inside < last) add(inside);
        }
    }
    /// Direction of the segment left by something seen edge-on: towards growing u, or growing v if vertical.
    gp_Vec along(const gp_Dir &plane) const {
        gp_Vec t = gp_Vec(plane).Crossed(gp_Vec(w)).Normalized();
        const double a = t.Dot(gp_Vec(x)), b = t.Dot(gp_Vec(y));
        if (a < -1e-9 || (std::abs(a) <= 1e-9 && b < 0)) t.Reverse();
        return t;
    }
    void silhouette(const std::vector<TopoDS_Edge> &edges, const gp_Dir &plane) {
        const auto t = along(plane);
        gp_Pnt low = BRep_Tool::Pnt(TopExp::FirstVertex(edges.front())), high = low;
        for (const auto &edge : edges) extent(edge, t, low, high);
        flush();
        segment(uv(low), uv(high));
        // Which edges reach each end, and with which of theirs.
        for (const auto &edge : edges) {
            BRepAdaptor_Curve curve(edge);
            gp_Pnt a = curve.Value(curve.FirstParameter()), b = curve.Value(curve.LastParameter());
            if (edge.Orientation() == TopAbs_REVERSED) std::swap(a, b);
            // A whole circle starts wherever its seam is, which says nothing.
            const bool whole = curve.GetType() == GeomAbs_Circle
                && curve.LastParameter()-curve.FirstParameter() > 2*std::numbers::pi - 1e-7;
            gp_Pnt first = a, last = a;
            extent(edge, t, first, last);
            const auto reach = [&](size_t end, const gp_Pnt &own, const gp_Pnt &at) {
                if (std::abs(gp_Vec(at, own).Dot(t)) > 1e-4) return;
                const bool starts = !whole && std::abs(gp_Vec(at, a).Dot(t)) <= 1e-4;
                const bool ends = !whole && std::abs(gp_Vec(at, b).Dot(t)) <= 1e-4;
                if (starts) tags[end].push_back(tag(edge, FX_LEAVES));
                if (ends) tags[end].push_back(tag(edge, FX_ARRIVES));
                if (!starts && !ends) tags[end].push_back(tag(edge, FX_REACHES));
            };
            reach(0, first, low);
            reach(1, last, high);
        }
        flush();
    }
    void edge(const TopoDS_Edge &edge) {
        BRepAdaptor_Curve curve(edge);
        supported(curve);
        const bool reversed = edge.Orientation() == TopAbs_REVERSED;
        double first = curve.FirstParameter(), last = curve.LastParameter();
        if (curve.GetType() == GeomAbs_Line) {
            auto a = uv(curve.Value(first)), b = uv(curve.Value(last));
            if (reversed) std::swap(a, b);
            if (!same(a, b)) side(a, b, 0, edge); // End-on: its neighbours already meet there.
            return;
        }
        const auto circle = curve.Circle();
        const auto axis = circle.Axis().Direction();
        const double sweep = last - first;
        if (axis.IsNormal(w, 1e-7)) return silhouette({edge}, axis);
        if (!axis.IsParallel(w, 1e-7))
            throw std::runtime_error("La circunferencia está inclinada respecto al boceto y se proyectaría como elipse, que el boceto no admite");
        if (sweep > 2*std::numbers::pi - 1e-7) {
            flush();
            const auto center = uv(circle.Location());
            circles.push_back({center.u, center.v, circle.Radius()});
            circleEdges.push_back(tag(edge, FX_REACHES).edge);
            return;
        }
        const double turn = (axis.Dot(w) > 0) != reversed ? 1 : -1;
        const double bulge = turn * std::tan(sweep/8);
        for (int i = 0; i < 2; ++i) {
            const int k = reversed ? 2 - i : i, next = reversed ? k - 1 : k + 1;
            side(uv(curve.Value(first + sweep*k/2)), uv(curve.Value(first + sweep*next/2)), bulge, edge);
        }
    }
};

gp_Ax3 faceAxes(const TopoDS_Shape &shape, uint32_t number) {
    auto face = selectedFace(shape,number);
    BRepAdaptor_Surface surface(face);
    if (surface.GetType()!=GeomAbs_Plane) throw std::runtime_error("Selecciona una cara plana");
    GProp_GProps props;
    BRepGProp::SurfaceProperties(face,props);
    auto n = surface.Plane().Axis().Direction();
    // Reflections and some chamfers leave left-handed planes, whose surface normal opposes the axis.
    if ((face.Orientation()==TopAbs_REVERSED) == surface.Plane().Direct()) n.Reverse();
    auto u = std::abs(n.X()) < 0.95 ? gp::DX() : gp::DY();
    return gp_Ax3(props.CentreOfMass(),n,u);
}

/// Open CASCADE sews the shell in the order in which it stores the inner faces. Those that do not touch the opening are
/// stored by memory address, so with two or more the numbering changed between runs. This sews in one fixed order,
/// among those Open CASCADE could have used: a face whose number never changed keeps it.
TopoDS_Shape settled(const TopoDS_Shape &result, BRepBuilderAPI_MakeShape &maker, const TopoDS_Shape &shape, const TopoDS_Face &opening) {
    BRep_Builder builder;
    TopoDS_Compound outside;
    builder.MakeCompound(outside);
    for (TopExp_Explorer it(shape, TopAbs_FACE); it.More(); it.Next())
        if (!it.Current().IsSame(opening)) builder.Add(outside, it.Current());
    NCollection_IndexedDataMap<TopoDS_Shape, NCollection_List<TopoDS_Shape>, TopTools_ShapeMapHasher> around;
    TopExp::MapShapesAndUniqueAncestors(outside, TopAbs_VERTEX, TopAbs_EDGE, around);
    TopExp::MapShapesAndUniqueAncestors(outside, TopAbs_EDGE, TopAbs_FACE, around);
    ShapeMap inside;
    const auto add = [&](const NCollection_List<TopoDS_Shape> &faces) {
        for (const auto &face : faces) if (face.ShapeType() == TopAbs_FACE) inside.Add(face);
    };
    add(maker.Modified(opening));
    // Faces along each edge of the opening, then the tubes of the edges that reach its ends.
    for (TopExp_Explorer it(opening.Oriented(TopAbs_FORWARD), TopAbs_EDGE); it.More(); it.Next()) {
        TopoDS_Vertex ends[2];
        TopExp::Vertices(TopoDS::Edge(it.Current()), ends[0], ends[1]);
        for (const TopoDS_Shape &part : {it.Current(), TopoDS_Shape(ends[0]), TopoDS_Shape(ends[1])})
            if (const auto *sources = around.Seek(part)) for (const auto &source : *sources) add(maker.Generated(source));
    }
    const int touching = inside.Extent();
    for (auto type : {TopAbs_FACE, TopAbs_EDGE, TopAbs_VERTEX}) {
        ShapeMap sources;
        TopExp::MapShapes(shape, type, sources);
        for (const auto &source : sources) add(maker.Generated(source));
    }
    if (inside.Extent() < touching + 2) return result;
    BRepTools_Quilt inner, all;
    for (const auto &face : inside) inner.Add(face);
    all.Add(outside);
    for (TopExp_Explorer it(inner.Shells(), TopAbs_FACE); it.More(); it.Next()) all.Add(it.Current());
    ShapeMap faces;
    TopExp::MapShapes(result, TopAbs_FACE, faces);
    const auto shells = all.Shells();
    TopoDS_Solid solid;
    builder.MakeSolid(solid);
    int placed = 0;
    for (TopExp_Explorer sewn(shells, TopAbs_SHELL); sewn.More(); sewn.Next()) {
        TopoDS_Shell shell;
        builder.MakeShell(shell);
        for (TopExp_Explorer it(sewn.Current(), TopAbs_FACE); it.More(); it.Next())
            if (const int index = faces.FindIndex(it.Current())) { builder.Add(shell, faces(index)); ++placed; }
        shell.Closed(BRep_Tool::IsClosed(shell));
        builder.Add(solid, shell);
    }
    solid.Closed(true);
    return placed == faces.Extent() ? solid : result;
}

Traced hollowed(const TopoDS_Shape &shape, const TopoDS_Face &opening, double thickness) {
    NCollection_List<TopoDS_Shape> openings;
    openings.Append(opening);
    BRepOffsetAPI_MakeThickSolid shell;
    shell.MakeThickSolidByJoin(shape, openings, -thickness, 1e-5);
    if (!shell.IsDone()) return {};
    const auto before = numbered(shape, 1);
    auto faces = followed(before, shell);
    nameGenerated(faces, shell, shape, shape, before);
    return {settled(shell.Shape(), shell, shape, opening), faces};
}

/// The body without its cavity. `inside` holds the origins of the faces of the cavity.
Traced carved(const TopoDS_Shape &shape, const TopoDS_Shape &cavity, Faces faces, const Faces &inside) {
    BRepAlgoAPI_Cut walls(shape, cavity);
    if (!walls.IsDone() || walls.HasErrors()) return {};
    join(faces, inside);
    return {walls.Shape(), followed(faces, walls)};
}

/// Exact cavity of a convex body with flat faces: what lies deeper than `thickness` under every other face.
Traced hollowedFlat(const TopoDS_Shape &shape, uint32_t opening, double thickness) {
    TopoDS_Shape cavity = shape;
    const auto before = numbered(shape, 1);
    auto inside = before;
    uint32_t number = 0;
    for (TopExp_Explorer it(shape, TopAbs_FACE); it.More(); it.Next()) {
        const auto axes = faceAxes(shape, ++number);
        const gp_Vec outwards(axes.Direction());
        for (TopExp_Explorer v(shape, TopAbs_VERTEX); v.More(); v.Next())
            if (gp_Vec(axes.Location(), BRep_Tool::Pnt(TopoDS::Vertex(v.Current()))).Dot(outwards) > 1e-6) return {};
        if (number == opening) continue;
        const gp_Pln limit(axes.Location().Translated(outwards * -thickness), axes.Direction());
        const auto wall = BRepBuilderAPI_MakeFace(limit).Face();
        name(inside, wall, {0, 1, number, FX_GENERATED});
        BRepAlgoAPI_Cut operation(cavity, BRepPrimAPI_MakeHalfSpace(wall, axes.Location()).Solid());
        if (!operation.IsDone() || operation.HasErrors()) return {};
        cavity = operation.Shape();
        inside = followed(inside, operation);
    }
    return carved(shape, cavity, before, inside);
}

/// Offsets the whole body and then opens the cavity. Works where the opening is tangent to a rounded edge.
Traced hollowedRound(const TopoDS_Shape &shape, uint32_t opening, double thickness) {
    for (TopExp_Explorer it(shape, TopAbs_FACE); it.More(); it.Next()) {
        BRepAdaptor_Surface surface(TopoDS::Face(it.Current()));
        const auto type = surface.GetType();
        const double radius = type == GeomAbs_Cylinder ? surface.Cylinder().Radius() : type == GeomAbs_Sphere ? surface.Sphere().Radius()
            : type == GeomAbs_Torus ? surface.Torus().MinorRadius() : thickness * 2;
        // Open CASCADE can crash, not just fail, when an offset uses up a rounding.
        if (radius < thickness * 1.001) throw std::runtime_error("No se pudo vaciar. Usa un espesor menor que el radio de los redondeos");
    }
    const auto direction = faceAxes(shape, opening).Direction();
    BRepOffsetAPI_MakeOffsetShape inner;
    inner.PerformByJoin(shape, -thickness, 1e-5, BRepOffset_Skin, false, false, GeomAbs_Intersection);
    // Open CASCADE can say it is done and give no shape.
    if (!inner.IsDone() || inner.Shape().IsNull() || inner.Shape().ShapeType() != TopAbs_SOLID || !BRepCheck_Analyzer(inner.Shape()).IsValid()) return {};
    const auto &floors = inner.Generated(selectedFace(shape, opening));
    if (floors.IsEmpty()) return {};
    const auto floor = floors.First();
    const auto before = numbered(shape, 1);
    Faces inside;
    nameGenerated(inside, inner, shape, shape, before);
    BRepPrimAPI_MakePrism shaft(floor, gp_Vec(direction) * thickness, true);
    // The walls of the shaft come from the opening and from whatever the offset of each neighbour came from.
    nameGenerated(inside, shaft, floor, inner.Shape(), Faces(inside));
    // Part of its end survives beside a concave edge, where the shaft is wider than the opening.
    name(inside, shaft.LastShape(), {0, 1, opening, FX_GENERATED});
    BRepAlgoAPI_Fuse open(inner.Shape(), shaft.Shape());
    if (!open.IsDone() || open.HasErrors()) return {};
    return carved(shape, open.Shape(), before, followed(inside, open));
}

/// A profile drawn on the XY plane, raised from or sunk into a flat face.
template<class Profile>
FXShape *raised(const FXShape *base, uint32_t face, double depth, int subtract, size_t loops, Profile drawn, bool spline = false) {
    dimension(depth);
    auto body = detached(base);
    body.spline = body.spline || spline;
    auto axes = faceAxes(body.shape,face);
    gp_Trsf placement;
    placement.SetDisplacement(gp_Ax3(),axes);
    auto profile = BRepBuilderAPI_Transform(drawn(),placement,true).Shape();
    BRepPrimAPI_MakePrism tool(profile,gp_Vec(axes.Direction())*(subtract ? -depth : depth));
    auto faces = swept(tool.Prism(),profile,{},loops);
    join(faces,numbered(body.shape,1));
    return (subtract ? cut : fuse)(body,tool.Shape(),faces);
}

template<class Builder>
FXShape *dressed(Builder &builder, const TopoDS_Shape &shape, bool spline);

template<class Builder>
FXShape *dressEdges(Builder &builder, const TopoDS_Shape &shape, uint32_t face, uint32_t edge, double size, bool spline) {
    if (face && edge) throw std::runtime_error("Elige una cara o una arista");
    ShapeMap edges;
    if (face) TopExp::MapShapes(selectedFace(shape, face), TopAbs_EDGE, edges);
    else TopExp::MapShapes(shape, TopAbs_EDGE, edges);
    if (edge > static_cast<uint32_t>(edges.Extent())) throw std::runtime_error("Arista inexistente");
    for (int i = 1; i <= edges.Extent(); ++i) {
        if (edge && edge != static_cast<uint32_t>(i)) continue;
        const auto &e = TopoDS::Edge(edges(i));
        if (!BRep_Tool::Degenerated(e) && !builder.Contour(e)) builder.Add(size, e);
    }
    if (!builder.NbContours()) throw std::runtime_error("No hay aristas compatibles en la selección");
    return dressed(builder, shape, spline);
}

template<class Builder>
FXShape *dressed(Builder &builder, const TopoDS_Shape &shape, bool spline) {
    builder.Build();
    if (!builder.IsDone()) throw std::runtime_error("Prueba una medida menor u otra arista");
    const auto before = numbered(shape, 1);
    auto faces = followed(before, builder);
    nameGenerated(faces, builder, shape, shape, before);
    return checked(builder.Shape(), faces, false, spline);
}

/// The edge a detail with two measures works on. `shape` is the detached copy of `base`, which has the same numbers.
TopoDS_Edge lone(const FXShape *base, const TopoDS_Shape &shape, uint32_t edge) {
    ShapeMap edges, originals;
    TopExp::MapShapes(shape, TopAbs_EDGE, edges);
    TopExp::MapShapes(shapeOf(base), TopAbs_EDGE, originals);
    if (!edge || edge > static_cast<uint32_t>(edges.Extent())) throw std::runtime_error("Arista inexistente");
    const auto found = TopoDS::Edge(edges(static_cast<int>(edge)));
    if (BRep_Tool::Degenerated(found)) throw std::runtime_error("La arista no tiene longitud");
    // Asked of the body itself: the copy forgets the seams that a cut left with a single side.
    const auto original = TopoDS::Edge(originals(static_cast<int>(edge)));
    for (TopExp_Explorer face(shapeOf(base), TopAbs_FACE); face.More(); face.Next())
        if (BRep_Tool::IsClosed(original, TopoDS::Face(face.Current())))
            throw std::runtime_error("No se puede usar la costura de una cara");
    TopoDS_Vertex first, last;
    TopExp::Vertices(found, first, last);
    if (first.IsNull() || last.IsNull() || first.IsSame(last)) throw std::runtime_error("Elige una arista abierta, con dos extremos");
    const auto type = BRepAdaptor_Curve(found).GetType();
    if (type != GeomAbs_Line && type != GeomAbs_Circle) throw std::runtime_error("Elige una arista recta o un arco");
    return found;
}

/// Builds the one contour that `builder` has and accepts it only as a single solid that did not grow.
/// A measure that does not fit the faces beside the edge would run over others, which Open CASCADE may accept.
template<class Builder>
FXShape *dressedAlone(Builder &builder, const FXShape *base, const TopoDS_Shape &shape, const TopoDS_Edge &edge) {
    if (builder.NbContours() != 1 || builder.NbEdges(1) != 1)
        throw std::runtime_error("La arista continúa tangente en otras. Elige una que termine en esquinas");
    std::unique_ptr<FXShape> result(dressed(builder, shape, base->spline));
    ShapeMap ends;
    TopExp::MapShapes(edge, TopAbs_VERTEX, ends);
    for (TopExp_Explorer face(shape, TopAbs_FACE); face.More(); face.Next()) {
        ShapeMap corners;
        TopExp::MapShapes(face.Current(), TopAbs_VERTEX, corners);
        bool touches = false;
        for (int i = 1; i <= ends.Extent(); ++i) touches = touches || corners.Contains(ends(i));
        if (!touches && (builder.IsDeleted(face.Current()) || !builder.Modified(face.Current()).IsEmpty()))
            throw std::runtime_error("Prueba una medida menor u otra arista");
    }
    int solids = 0;
    for (TopExp_Explorer solid(result->shape, TopAbs_SOLID); solid.More(); solid.Next()) ++solids;
    const auto &before = measured(*base), &after = measured(*result);
    if (solids != 1 || std::abs(after.volume - before.volume) <= 1e-9) throw std::runtime_error("Prueba una medida menor u otra arista");
    for (int i = 0; i < 3; ++i)
        if (after.min[i] < before.min[i] - 1e-4 || after.max[i] > before.max[i] + 1e-4)
            throw std::runtime_error("Prueba una medida menor u otra arista");
    return result.release();
}
}

int fx_overlap(const FXShape *a, const FXShape *b, double *volume, FXError *error) {
    return guarded(error,[&] {
        if (!volume) throw std::runtime_error("Falta volumen");
        const Pair pair(a,b);
        BRepAlgoAPI_Common common(pair.base.shape,pair.tool);
        if (!common.IsDone() || common.HasErrors()) throw std::runtime_error("No se pudo calcular la interferencia");
        GProp_GProps props;
        BRepGProp::VolumeProperties(common.Shape(),props);
        *volume = props.Mass();
        return 1;
    });
}

FXShape *fx_edges(const FXShape *base, uint32_t face, uint32_t edge, int chamfer, double size, FXError *error) {
    return guarded(error, [&] {
        dimension(size);
        const auto shape = detached(base).shape;
        if (chamfer) {
            BRepFilletAPI_MakeChamfer builder(shape);
            return dressEdges(builder, shape, face, edge, size, base->spline);
        }
        BRepFilletAPI_MakeFillet builder(shape);
        return dressEdges(builder, shape, face, edge, size, base->spline);
    });
}

FXShape *fx_fillet_linear(const FXShape *base, uint32_t edge, uint32_t startVertex,
                          double startRadius, double endRadius, FXError *error) {
    return guarded(error, [&] {
        dimension(startRadius);
        dimension(endRadius);
        const auto shape = detached(base).shape;
        const auto chosen = lone(base, shape, edge);
        ShapeMap vertices;
        TopExp::MapShapes(shape, TopAbs_VERTEX, vertices);
        TopoDS_Vertex first, last;
        TopExp::Vertices(chosen, first, last);
        if (startVertex != static_cast<uint32_t>(vertices.FindIndex(first)) && startVertex != static_cast<uint32_t>(vertices.FindIndex(last)))
            throw std::runtime_error("El extremo inicial no es de esta arista");
        BRepFilletAPI_MakeFillet builder(shape);
        builder.Add(chosen);
        const bool forward = builder.NbContours() == 1 &&
            static_cast<uint32_t>(vertices.FindIndex(builder.FirstVertex(1))) == startVertex;
        builder.Remove(chosen);
        // With two radii Open CASCADE eases in and out instead of following the length. Through this many points
        // along a straight line the radius stays within 0.001 mm of it.
        constexpr int points = 33;
        NCollection_Array1<gp_Pnt2d> law(1, points);
        const double from = forward ? startRadius : endRadius, to = forward ? endRadius : startRadius;
        for (int i = 0; i < points; ++i) {
            const double at = i / (points - 1.0);
            law(i + 1) = gp_Pnt2d(at, from + (to - from) * at);
        }
        if (startRadius == endRadius) builder.Add(startRadius, chosen);
        else builder.Add(law, chosen);
        return dressedAlone(builder, base, shape, chosen);
    });
}

FXShape *fx_chamfer_distances(const FXShape *base, uint32_t edge, uint32_t face,
                              double distance, double other, FXError *error) {
    return guarded(error, [&] {
        dimension(distance);
        dimension(other);
        const auto shape = detached(base).shape;
        const auto chosen = lone(base, shape, edge);
        const auto side = selectedFace(shape, face);
        ShapeMap around;
        TopExp::MapShapes(side, TopAbs_EDGE, around);
        if (!around.Contains(chosen)) throw std::runtime_error("La cara no toca esta arista");
        BRepFilletAPI_MakeChamfer builder(shape);
        builder.Add(distance, other, chosen, side);
        return dressedAlone(builder, base, shape, chosen);
    });
}

int fx_vertex_point(const FXShape *handle, uint32_t vertex, FXVector *result, FXError *error) {
    return guarded(error, [&] {
        if (!result) throw std::runtime_error("Falta el resultado");
        ShapeMap vertices;
        TopExp::MapShapes(shapeOf(handle), TopAbs_VERTEX, vertices);
        if (!vertex || vertex > static_cast<uint32_t>(vertices.Extent())) throw std::runtime_error("Vértice inexistente");
        const auto at = BRep_Tool::Pnt(TopoDS::Vertex(vertices(static_cast<int>(vertex))));
        *result = {at.X(), at.Y(), at.Z()};
        return 1;
    });
}

FXShape *fx_shell(const FXShape *base, uint32_t face, double thickness, FXError *error) {
    return guarded(error, [&] {
        dimension(thickness);
        // Offsetting a spline surface can end the process inside Open CASCADE (BRepOffset_Tool::Inter3D), which no catch stops.
        if (base && base->spline) throw std::runtime_error("No se puede vaciar un cuerpo con splines: Open CASCADE no lo hace de forma fiable");
        const auto body = detached(base);
        const auto &shape = body.shape;
        const auto &before = measured(body);
        for (int i = 0; i < 3; ++i)
            if (thickness >= before.max[i] - before.min[i])
                throw std::runtime_error("Espesor excesivo para este cuerpo");
        const auto accepted = [&](const Traced &candidate) {
            if (candidate.shape.IsNull()) throw std::runtime_error("No se pudo vaciar. Prueba un espesor menor");
            std::unique_ptr<FXShape> result(checked(candidate.shape, candidate.faces, false, body.spline));
            const auto &after = measured(*result);
            if (after.volume >= before.volume * (1 - 1e-4)) throw std::runtime_error("El vaciado no retiró material");
            for (int i = 0; i < 3; ++i)
                if (after.min[i] < before.min[i] - 1e-4 || after.max[i] > before.max[i] + 1e-4)
                    throw std::runtime_error("El vaciado excede los límites del cuerpo");
            return result.release();
        };
        const auto opening = selectedFace(shape, face);
        if (auto *result = guarded(nullptr, [&] { return accepted(hollowed(shape, opening, thickness)); })) return result;
        if (auto *result = guarded(nullptr, [&] { return accepted(hollowedFlat(shape, face, thickness)); })) return result;
        return accepted(hollowedRound(shape, face, thickness));
    });
}

int fx_frame(const FXShape *base, uint32_t face, FXFrame *frame, FXError *error) {
    return guarded(error,[&] {
        if (!frame) throw std::runtime_error("Falta el plano");
        auto axes = faceAxes(shapeOf(base),face);
        auto xyz = [](const auto &p) { return FXVector{p.X(),p.Y(),p.Z()}; };
        *frame = {xyz(axes.Location()),xyz(axes.XDirection()),xyz(axes.YDirection())};
        return 1;
    });
}

int fx_project(const FXShape *handle, uint32_t face, uint32_t edge, int plane, const FXFrame *frame, FXProjection *out, FXError *error) {
    if (out) *out = {};
    return guarded(error,[&] {
        if (!out) throw std::runtime_error("Falta el resultado");
        const auto &shape = shapeOf(handle);
        gp_Pnt origin;
        gp_Vec x, y;
        if (frame) {
            const auto vec = [](const FXVector &v) { return gp_Vec(v.x, v.y, v.z); };
            origin = gp_Pnt(vec(frame->origin).XYZ());
            x = vec(frame->u); y = vec(frame->v);
            // Written so that NaN fails.
            if (!(std::abs(x.Magnitude()-1) < 1e-6 && std::abs(y.Magnitude()-1) < 1e-6 && std::abs(x.Dot(y)) < 1e-6))
                throw std::runtime_error("Plano no válido");
            for (double value : {origin.X(), origin.Y(), origin.Z()}) coordinate(value);
        } else {
            x = gp_Vec(point(plane,1,0).XYZ());
            y = gp_Vec(point(plane,0,1).XYZ());
        }
        ShapeMap edges;
        TopExp::MapShapes(shape, TopAbs_EDGE, edges);
        Projector projector{origin, gp_Dir(x), gp_Dir(y), gp_Dir(x.Crossed(y)), {}, {}, {}, {}, edges, {}, {}, {}};
        if (edge) {
            if (edge > static_cast<uint32_t>(edges.Extent())) throw std::runtime_error("Arista inexistente");
            auto selected = TopoDS::Edge(edges(static_cast<int>(edge)));
            if (face) {
                bool found = false;
                for (TopExp_Explorer it(selectedFace(shape, face), TopAbs_EDGE); it.More() && !found; it.Next())
                    if (it.Current().IsSame(selected)) { selected = TopoDS::Edge(it.Current()); found = true; }
                if (!found) throw std::runtime_error("La arista no bordea esa cara");
            }
            if (BRep_Tool::Degenerated(selected)) throw std::runtime_error("La arista es un punto y no se puede proyectar");
            projector.edge(selected);
            if (projector.run.empty() && projector.chains.empty() && projector.circles.empty()) { // A line seen end-on.
                projector.run.push_back(projector.uv(BRep_Tool::Pnt(TopExp::FirstVertex(selected))));
                projector.tags.push_back({projector.tag(selected, FX_LEAVES), projector.tag(selected, FX_ARRIVES)});
            }
            projector.flush();
        } else {
            if (!face) throw std::runtime_error("Elige una cara o una arista");
            const auto selected = selectedFace(shape, face);
            const auto outer = BRepTools::OuterWire(selected);
            std::vector<TopoDS_Shape> wires{outer};
            for (TopoDS_Iterator it(selected); it.More(); it.Next())
                if (it.Value().ShapeType() == TopAbs_WIRE && !it.Value().IsSame(outer)) wires.push_back(it.Value());
            BRepAdaptor_Surface surface(selected);
            const bool endOn = surface.GetType() == GeomAbs_Plane && surface.Plane().Axis().Direction().IsNormal(projector.w, 1e-7);
            for (const auto &wire : wires) {
                std::vector<TopoDS_Edge> sides;
                for (BRepTools_WireExplorer it(TopoDS::Wire(wire), selected); it.More(); it.Next()) {
                    const auto &side = it.Current();
                    // A seam is not part of the boundary.
                    if (!BRep_Tool::Degenerated(side) && !BRep_Tool::IsClosed(side, selected)) sides.push_back(side);
                }
                if (sides.empty()) continue;
                // Holes add nothing to the segment of a flat face seen edge-on.
                if (endOn) { projector.silhouette(sides, surface.Plane().Axis().Direction()); break; }
                // Start at the lowest edge number, not wherever the wire happens to be stored.
                std::rotate(sides.begin(), std::min_element(sides.begin(), sides.end(), [&](const auto &a, const auto &b) {
                    return edges.FindIndex(a) < edges.FindIndex(b);
                }), sides.end());
                for (const auto &side : sides) projector.edge(side);
                projector.flush();
            }
        }
        if (projector.chains.empty() && projector.circles.empty()) throw std::runtime_error("No hay geometría que proyectar");
        auto points = std::make_unique<FXPoint[]>(projector.points.size());
        std::copy(projector.points.begin(), projector.points.end(), points.get());
        auto chains = std::make_unique<FXChain[]>(projector.chains.size());
        std::copy(projector.chains.begin(), projector.chains.end(), chains.get());
        auto circles = std::make_unique<FXBore[]>(projector.circles.size());
        std::copy(projector.circles.begin(), projector.circles.end(), circles.get());
        for (size_t i = 0; i < projector.circleEdges.size(); ++i)
            projector.sources.push_back({static_cast<uint32_t>(projector.points.size() + i), projector.circleEdges[i], FX_REACHES});
        auto sources = std::make_unique<FXSource[]>(projector.sources.size());
        std::copy(projector.sources.begin(), projector.sources.end(), sources.get());
        *out = {points.release(), chains.release(), projector.chains.size(), circles.release(), projector.circles.size(),
                sources.release(), projector.sources.size()};
        return 1;
    });
}

void fx_free_projection(FXProjection result) {
    delete[] result.points; delete[] result.chains; delete[] result.circles; delete[] result.sources;
}

FXShape *fx_relief(const FXShape *base, uint32_t face, const FXPoint *points, size_t count, const FXBore *bores, size_t holes,
                   double depth, int subtract, FXError *error) {
    return guarded(error,[&] {
        return raised(base,face,depth,subtract,1,[&] { return polygonFace(0, points, count, bores, holes); });
    });
}

FXShape *fx_relief_region(const FXShape *base, uint32_t face, const FXLoop *loops, size_t count, const FXBore *bores, size_t holes,
                          double depth, int subtract, FXError *error) {
    return guarded(error,[&] {
        return raised(base,face,depth,subtract,count,[&] { return regionFace(0, loops, count, bores, holes); },splined(loops,count));
    });
}

FXShape *fx_draft_faces(const FXShape *base, uint32_t neutral, const uint32_t *faces, size_t count,
                        double degrees, FXError *error) {
    return guarded(error,[&] {
        if (!std::isfinite(degrees) || std::abs(degrees) < 0.001 || std::abs(degrees) >= 90)
            throw std::runtime_error("Usa un ángulo mayor que 0° y menor que 90°");
        if (!faces || count < 1 || count > 1000) throw std::runtime_error("Elige al menos una pared");
        const auto body = detached(base);
        const auto axes = faceAxes(body.shape,neutral);
        // The outward normal points away from the material, also on a bottom face.
        const gp_Dir pull = axes.Direction().Reversed();
        const gp_Pln plane(axes.Location(),pull);
        BRepOffsetAPI_DraftAngle operation(body.shape);
        std::vector<uint32_t> seen;
        std::vector<TopoDS_Face> walls;
        for (size_t i = 0; i < count; ++i) {
            const auto number = faces[i];
            const std::string name = "la cara " + std::to_string(number);
            if (number == neutral) throw std::runtime_error("La cara neutra no puede ser una pared");
            if (std::find(seen.begin(),seen.end(),number) != seen.end()) throw std::runtime_error("Hay una pared repetida");
            seen.push_back(number);
            const auto face = selectedFace(body.shape,number);
            const BRepAdaptor_Surface surface(face);
            const auto type = surface.GetType();
            if (type != GeomAbs_Plane && type != GeomAbs_Cylinder && type != GeomAbs_Cone)
                throw std::runtime_error("Solo admiten desmoldeo las caras planas, cilíndricas o cónicas: revisa " + name);
            if (type == GeomAbs_Plane && surface.Plane().Axis().Direction().IsParallel(pull,1e-6))
                throw std::runtime_error("La pared no puede ser paralela a la cara neutra: revisa " + name);
            operation.Add(face,pull,degrees * std::numbers::pi / 180,plane);
            if (!operation.AddDone()) throw std::runtime_error("No se puede desmoldear " + name);
            walls.push_back(face);
        }
        operation.Build();
        if (!operation.IsDone())
            throw std::runtime_error("Las paredes no se pueden cerrar con ese ángulo. Prueba uno menor");
        const auto result = operation.Shape();
        // Open CASCADE accepts a cone that runs past its apex, which folds the solid over itself.
        for (TopExp_Explorer it(result,TopAbs_FACE); it.More(); it.Next()) {
            const BRepAdaptor_Surface surface(TopoDS::Face(it.Current()));
            if (surface.GetType() != GeomAbs_Cone) continue;
            const auto cone = surface.Cone();
            const auto radius = [&](double v) { return cone.RefRadius() + v * std::sin(cone.SemiAngle()); };
            if (radius(surface.FirstVParameter()) * radius(surface.LastVParameter()) < -1e-9)
                throw std::runtime_error("Una pared redonda se cierra sobre sí misma con ese ángulo. Prueba uno menor");
        }
        return checked(result,followed(numbered(body.shape,1),operation),base->assembly,base->spline);
    });
}

/// Up to the next face: what is left of a long wall once the body is taken out, from the plane where it starts.
static TopoDS_Shape upTo(const TopoDS_Shape &tool, const TopoDS_Shape &body, const gp_Pnt &origin, const gp_Vec &way,
                         double reach, Faces &faces) {
    BRepAlgoAPI_Cut open(tool,body);
    if (!open.IsDone() || open.HasErrors()) throw std::runtime_error("No se pudo recortar la nervadura");
    faces = followed(faces,open);
    const auto along = [&](const TopoDS_Shape &vertex) {
        return gp_Vec(origin,BRep_Tool::Pnt(TopoDS::Vertex(vertex))).Dot(way);
    };
    BRep_Builder builder;
    TopoDS_Compound kept;
    builder.MakeCompound(kept);
    TopoDS_Shape only;
    int count = 0;
    for (TopExp_Explorer solid(open.Shape(),TopAbs_SOLID); solid.More(); solid.Next()) {
        double nearest = reach, farthest = 0;
        for (TopExp_Explorer v(solid.Current(),TopAbs_VERTEX); v.More(); v.Next()) {
            nearest = std::min(nearest,along(v.Current()));
            farthest = std::max(farthest,along(v.Current()));
        }
        if (nearest > 1e-6) continue;
        if (farthest > reach - 1e-6)
            throw std::runtime_error("No hay una cara que detenga toda la sección. Usa una altura fija o cambia el trazado");
        builder.Add(kept,solid.Current());
        only = solid.Current();
        ++count;
    }
    if (!count) throw std::runtime_error("La nervadura empieza dentro de la pieza: invierte la dirección");
    return count == 1 ? only : TopoDS_Shape(kept);
}

static double ribReach(const FXMeasure &size) {
    return 2 * std::hypot(size.max[0]-size.min[0], size.max[1]-size.min[1], size.max[2]-size.min[2]) + 10;
}

FXShape *fx_rib(const FXShape *base, uint32_t face, const FXLoop *path, double thickness, int side, int reversed,
                double height, FXError *error) {
    return guarded(error,[&] {
        if (!path) throw std::runtime_error("Falta el trazado");
        dimension(thickness);
        if (height != 0) dimension(height);
        auto body = detached(base);
        body.spline = body.spline || splined(path,1);
        const auto axes = faceAxes(body.shape,face);
        const auto size = measured(body);
        // Longer than anything the wall could still meet.
        const double reach = height != 0 ? height : ribReach(size);
        Faces faces;
        auto tool = ribTool(*path,axes,thickness,side,reversed != 0,reach,faces);
        if (height == 0) tool = upTo(tool,body.shape,axes.Location(),gp_Vec(axes.Direction()) * (reversed ? -1 : 1),reach,faces);
        join(faces,numbered(body.shape,1));
        std::unique_ptr<FXShape> result(fuse(body,tool,faces));
        if (measured(*result).volume - size.volume <= 1e-9) throw std::runtime_error("La nervadura no añade material");
        return result.release();
    });
}

FXShape *fx_hole_tool(const FXShape *base, double u, double v, double diameter, int axis, FXError *error) {
    return guarded(error,[&] {
        coordinate(u); coordinate(v); dimension(diameter);
        const auto direction = normal(axis);
        const auto &bounds = measured(*base);
        const int component = 2 - axis;
        // Long enough both ways to go through wherever the copy ends up.
        const double reach = ribReach(bounds), middle = (bounds.min[component] + bounds.max[component]) / 2;
        BRepPrimAPI_MakeCylinder tool(gp_Ax2(point(axis,u,v,middle - reach/2),direction),diameter/2,reach);
        Faces faces;
        nameRound(faces,tool.Cylinder());
        return checked(tool.Shape(),faces);
    });
}

FXShape *fx_relief_tool(const FXShape *base, uint32_t face, const FXLoop *loops, size_t count, const FXBore *bores, size_t holes,
                        double depth, int subtract, FXError *error) {
    return guarded(error,[&] {
        dimension(depth);
        const auto axes = faceAxes(shapeOf(base),face);
        gp_Trsf placement;
        placement.SetDisplacement(gp_Ax3(),axes);
        const auto profile = BRepBuilderAPI_Transform(regionFace(0,loops,count,bores,holes),placement,true).Shape();
        BRepPrimAPI_MakePrism tool(profile,gp_Vec(axes.Direction())*(subtract ? -depth : depth));
        return checked(tool.Shape(),swept(tool.Prism(),profile,{},count),false,splined(loops,count));
    });
}

FXShape *fx_rib_tool(const FXShape *base, uint32_t face, const FXLoop *path, double thickness, int side, int reversed,
                     double height, FXError *error) {
    return guarded(error,[&] {
        if (!path) throw std::runtime_error("Falta el trazado");
        dimension(thickness);
        if (height != 0) dimension(height);
        Faces faces;
        const auto tool = ribTool(*path,faceAxes(shapeOf(base),face),thickness,side,reversed != 0,
                                  height != 0 ? height : ribReach(measured(*base)),faces);
        return checked(tool,faces,false,splined(path,1));
    });
}

FXShape *fx_up_to(const FXShape *tool, const FXShape *base, FXVector origin, FXVector way, FXError *error) {
    return guarded(error,[&] {
        const auto wall = detached(tool), body = detached(base);
        auto faces = numbered(wall.shape,1);
        const double reach = ribReach(measured(body));
        const auto result = upTo(wall.shape,body.shape,gp_Pnt(origin.x,origin.y,origin.z),gp_Vec(way.x,way.y,way.z),reach,faces);
        return checked(result,faces,true,wall.spline);
    });
}

FXShape *fx_move(const FXShape *shape, const double *m, FXError *error) {
    return guarded(error,[&] {
        if (!m) throw std::runtime_error("Falta el movimiento");
        for (int i = 0; i < 12; ++i) if (!std::isfinite(m[i])) throw std::runtime_error("Movimiento no válido");
        gp_Trsf motion;
        motion.SetValues(m[0],m[1],m[2],m[3], m[4],m[5],m[6],m[7], m[8],m[9],m[10],m[11]);
        const auto &input = shapeOf(shape);
        BRepBuilderAPI_Transform copy(input,motion,true);
        return checked(copy.Shape(),followed(numbered(input,1),copy),shape->assembly,shape->spline);
    });
}

FXShape *fx_press(const FXShape *base, uint32_t face, double distance, FXError *error) {
    return guarded(error,[&] {
        dimension(std::abs(distance));
        const auto body = detached(base);
        auto direction = faceAxes(body.shape,face).Direction();
        auto surface = selectedFace(body.shape,face);
        BRepPrimAPI_MakePrism tool(surface,gp_Vec(direction)*distance,true);
        const auto before = numbered(body.shape,1);
        auto faces = before;
        nameRole(faces,tool.FirstShape(),Start);
        nameRole(faces,tool.LastShape(),End);
        nameGenerated(faces,tool,surface,body.shape,before);
        return (distance < 0 ? cut : fuse)(body,tool.Shape(),faces);
    });
}

FXShape *fx_mirror(const FXShape *base, int plane, double offset, FXError *error) {
    return guarded(error,[&] {
        coordinate(offset);
        gp_Trsf t;
        t.SetMirror(gp_Ax2(point(plane,0,0,offset),normal(plane)));
        const auto &input = shapeOf(base);
        BRepBuilderAPI_Transform copy(input,t,true);
        return checked(copy.Shape(),followed(numbered(input,1),copy),base->assembly,base->spline);
    });
}

FXShape *fx_transform(const FXShape *base, double x, double y, double z, int axis, double degrees, FXError *error) {
    return guarded(error, [&] {
        coordinate(x); coordinate(y); coordinate(z);
        if (axis < 0 || axis > 2 || !std::isfinite(degrees))
            throw std::runtime_error("Eje o ángulo no válido");
        const auto &input = shapeOf(base);
        const auto &b = measured(*base);
        const gp_Pnt center((b.min[0]+b.max[0])/2, (b.min[1]+b.max[1])/2, (b.min[2]+b.max[2])/2);
        gp_Trsf motion;
        motion.SetRotation(gp_Ax1(center, normal(2-axis)), std::remainder(degrees, 360.0) * std::numbers::pi / 180);
        motion.SetTranslationPart(motion.TranslationPart() + gp_XYZ(x, y, z));
        BRepBuilderAPI_Transform copy(input, motion, true);
        return checked(copy.Shape(),followed(numbered(input,1),copy),base->assembly,base->spline);
    });
}
FXShape *fx_fuse(const FXShape *base, const FXShape *tool, FXError *error) {
    return guarded(error, [&] {
        const Pair pair(base, tool);
        return fuse(pair.base, pair.tool, pair.faces());
    });
}
FXShape *fx_common(const FXShape *base, const FXShape *tool, FXError *error) {
    return guarded(error, [&] {
        const Pair pair(base, tool);
        BRepAlgoAPI_Common op(pair.base.shape, pair.tool);
        if (!op.IsDone() || op.HasErrors()) throw std::runtime_error("Falló la intersección");
        return checked(op.Shape(), followed(pair.faces(), op), false, pair.base.spline);
    });
}
FXShape *fx_cut(const FXShape *base, const FXShape *tool, FXError *error) {
    return guarded(error, [&] {
        const Pair pair(base, tool);
        return cut(pair.base, pair.tool, pair.faces());
    });
}
FXShape *fx_hole(const FXShape *base, double u, double v, double diameter, int axis, FXError *error) {
    return guarded(error, [&] {
        coordinate(u); coordinate(v); dimension(diameter);
        const auto body = detached(base);
        const auto direction = normal(axis);
        const auto &bounds = measured(body);
        const int component = 2 - axis;
        const double start = bounds.min[component] - 1;
        const double height = bounds.max[component] - start + 1;
        const gp_Ax2 placement(point(axis, u, v, start), direction);
        BRepPrimAPI_MakeCylinder tool(placement, diameter / 2, height);
        auto faces = numbered(body.shape, 1);
        nameRound(faces, tool.Cylinder());
        return cut(body, tool.Shape(), faces);
    });
}
FXShape *fx_countersink(const FXShape *base, double u, double v, double diameter, double outer, int axis, FXError *error) {
    return guarded(error, [&] {
        dimension(outer); dimension(diameter);
        if (outer <= diameter) throw std::runtime_error("El avellanado debe superar el diámetro del agujero");
        std::unique_ptr<FXShape> hole(fx_hole(base,u,v,diameter,axis,error));
        if (!hole) return static_cast<FXShape *>(nullptr);
        const auto &bounds = measured(*base);
        const auto top = bounds.max[2-axis];
        const double depth = (outer-diameter)/2;
        if (depth >= top-bounds.min[2-axis]) throw std::runtime_error("Avellanado demasiado profundo");
        gp_Ax2 placement(point(axis,u,v,top-depth),normal(axis));
        BRepPrimAPI_MakeCone tool(placement,diameter/2,outer/2+1,depth+1);
        auto faces = recorded(*hole);
        nameRound(faces,tool.Cone(),Second);
        return cut(*hole,tool.Shape(),faces);
    });
}
