#include "internal.hpp"
#include <BRepSweep_Prism.hxx>
#include <BRepSweep_Revol.hxx>
#include <NCollection_List.hxx>
#include <TopExp.hxx>
#include <TopExp_Explorer.hxx>
#include <TopoDS.hxx>
#include <algorithm>
#include <tuple>

using namespace otriform;

namespace otriform {
void name(Faces &faces, const TopoDS_Shape &face, const FXOrigin &origin) {
    if (face.IsNull() || face.ShapeType() != TopAbs_FACE) return;
    auto *rows = faces.ChangeSeek(face);
    if (!rows) rows = &faces.ChangeFromIndex(faces.Add(face, {}));
    for (auto &row : *rows)
        if (row.input == origin.input && row.source == origin.source) {
            row.kind = std::min(row.kind, origin.kind); // Kept wins over generated for the same source.
            return;
        }
    rows->push_back(origin);
}

void join(Faces &faces, const Faces &others) {
    for (int i = 1; i <= others.Extent(); ++i) for (const auto &row : others(i)) name(faces, others.FindKey(i), row);
}

Faces numbered(const TopoDS_Shape &shape, uint32_t input, uint32_t kind) {
    Faces faces;
    uint32_t number = 0;
    for (TopExp_Explorer it(shape, TopAbs_FACE); it.More(); it.Next()) name(faces, it.Current(), {0, input, ++number, kind});
    return faces;
}

Faces recorded(const FXShape &shape) {
    Faces faces;
    auto row = shape.origins.begin();
    uint32_t number = 0;
    for (TopExp_Explorer it(shape.shape, TopAbs_FACE); it.More(); it.Next()) {
        ++number;
        for (; row != shape.origins.end() && row->face == number; ++row) name(faces, it.Current(), *row);
    }
    return faces;
}

Faces followed(const Faces &before, BRepBuilderAPI_MakeShape &maker) {
    Faces after;
    for (int i = 1; i <= before.Extent(); ++i) {
        const auto &face = before.FindKey(i);
        const auto &images = maker.Modified(face);
        for (const auto &row : before(i)) {
            for (const auto &image : images) name(after, image, row);
            if (images.IsEmpty() && !maker.IsDeleted(face)) name(after, face, row);
        }
    }
    return after;
}

void nameGenerated(Faces &faces, BRepBuilderAPI_MakeShape &maker, const TopoDS_Shape &part, const TopoDS_Shape &body, const Faces &before) {
    for (auto type : {TopAbs_FACE, TopAbs_EDGE, TopAbs_VERTEX}) {
        NCollection_IndexedDataMap<TopoDS_Shape, NCollection_List<TopoDS_Shape>, TopTools_ShapeMapHasher> owners;
        TopExp::MapShapesAndUniqueAncestors(body, type, TopAbs_FACE, owners);
        ShapeMap sources;
        TopExp::MapShapes(part, type, sources);
        for (const auto &source : sources) for (const auto &made : maker.Generated(source)) {
            const auto from = [&](const TopoDS_Shape &face) {
                if (const auto *rows = before.Seek(face))
                    for (auto row : *rows) { row.kind = FX_GENERATED; name(faces, made, row); }
            };
            if (type == TopAbs_FACE) from(source);
            else if (const auto *around = owners.Seek(source)) for (const auto &face : *around) from(face);
        }
    }
}

void nameRole(Faces &faces, const TopoDS_Shape &face, uint32_t role) { name(faces, face, {0, 0, role, FX_NEW}); }

void nameRound(Faces &faces, BRepPrim_OneAxis &solid, uint32_t shift) {
    nameRole(faces, solid.BottomFace(), Start + shift);
    nameRole(faces, solid.TopFace(), End + shift);
    nameRole(faces, solid.LateralFace(), Wall + shift);
}

template<class Sweep>
Faces swept(Sweep sweep, const TopoDS_Shape &profile, const std::vector<uint32_t> &sides, size_t loops) {
    Faces faces;
    nameRole(faces, sweep.FirstShape(), Start);
    nameRole(faces, sweep.LastShape(), End);
    uint32_t wire = 0, edge = 0;
    for (TopExp_Explorer w(profile, TopAbs_WIRE); w.More(); w.Next(), ++wire) {
        for (TopExp_Explorer e(w.Current(), TopAbs_EDGE); e.More(); e.Next(), ++edge) {
            const uint32_t role = wire >= loops ? Hole + wire - loops : Side + (edge < sides.size() ? sides[edge] : edge);
            nameRole(faces, sweep.Shape(e.Current()), role);
        }
    }
    return faces;
}
template Faces swept(BRepSweep_Prism, const TopoDS_Shape &, const std::vector<uint32_t> &, size_t);
template Faces swept(BRepSweep_Revol, const TopoDS_Shape &, const std::vector<uint32_t> &, size_t);

void nameGrid(Faces &faces, BRepBuilderAPI_MakeShape &maker, const TopoDS_Wire &a, const TopoDS_Wire &b, uint32_t stride) {
    uint32_t i = 0;
    for (TopExp_Explorer row(a, TopAbs_EDGE); row.More(); row.Next(), ++i) {
        ShapeMap made;
        for (const auto &face : maker.Generated(row.Current())) made.Add(face);
        uint32_t j = 0;
        for (TopExp_Explorer column(b, TopAbs_EDGE); column.More(); column.Next(), ++j)
            for (const auto &face : maker.Generated(column.Current()))
                if (made.Contains(face)) nameRole(faces, face, Side + i * stride + j);
    }
}

std::vector<FXOrigin> origins(const TopoDS_Shape &shape, const Faces &faces) {
    std::vector<FXOrigin> result;
    uint32_t number = 0;
    for (TopExp_Explorer it(shape, TopAbs_FACE); it.More(); it.Next()) {
        ++number;
        const auto *rows = faces.Seek(it.Current());
        if (!rows) result.push_back({number, 0, Unknown, FX_NEW});
        else for (auto row : *rows) { row.face = number; result.push_back(row); }
    }
    std::sort(result.begin(), result.end(), [](const auto &a, const auto &b) {
        return std::tie(a.face, a.kind, a.input, a.source) < std::tie(b.face, b.kind, b.input, b.source);
    });
    return result;
}
} // namespace otriform

int fx_origins(const FXShape *shape, const FXOrigin **rows, size_t *count, FXError *error) {
    return guarded(error, [&] {
        shapeOf(shape);
        if (!rows || !count) throw std::runtime_error("Falta el resultado");
        *rows = shape->origins.data();
        *count = shape->origins.size();
        return 1;
    });
}

int fx_edge_topology(const FXShape *handle, const FXEdgeTopology **rows, size_t *count, FXError *error) {
    return guarded(error, [&] {
        const auto &shape = shapeOf(handle);
        if (!rows || !count) throw std::runtime_error("Falta el resultado");
        if (handle->edges.empty()) {
            ShapeMap edges, vertices;
            TopExp::MapShapes(shape, TopAbs_EDGE, edges);
            TopExp::MapShapes(shape, TopAbs_VERTEX, vertices);
            std::vector<FXEdgeTopology> table(edges.Extent());
            uint32_t number = 0;
            for (TopExp_Explorer face(shape, TopAbs_FACE); face.More(); face.Next()) {
                ++number;
                for (TopExp_Explorer edge(face.Current(), TopAbs_EDGE); edge.More(); edge.Next()) {
                    auto &sides = table[edges.FindIndex(edge.Current()) - 1].faces;
                    if (!sides[0]) sides[0] = number;
                    else if (!sides[1]) sides[1] = number;
                }
            }
            for (int i = 1; i <= edges.Extent(); ++i) {
                auto &sides = table[i-1].faces;
                if (!sides[1]) sides[1] = sides[0]; // The pole of a sphere or the tip of a cone.
                TopoDS_Vertex ends[2];
                TopExp::Vertices(TopoDS::Edge(edges(i)), ends[0], ends[1]);
                for (int j : {0, 1}) if (!ends[j].IsNull()) table[i-1].vertices[j] = vertices.FindIndex(ends[j]);
            }
            handle->edges = std::move(table);
        }
        *rows = handle->edges.data();
        *count = handle->edges.size();
        return 1;
    });
}
