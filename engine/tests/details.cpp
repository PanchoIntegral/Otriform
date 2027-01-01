// Details with two measures, checked against values worked out by hand for a 60 x 40 x 10 box.
#include "otriform.h"
#include <cmath>
#include <limits>
#include <memory>
#include <numbers>
#include <string>
#include <tuple>
#include <utility>
#include <vector>

void check(bool condition, const char *message);

namespace {
using Shape = std::unique_ptr<FXShape, decltype(&fx_free_shape)>;
FXError error{};
Shape own(FXShape *shape) { return {shape, fx_free_shape}; }
double volume(const Shape &shape) {
    FXMeasure m{};
    check(shape && fx_measure(shape.get(), &m, &error), error.message);
    return m.volume;
}
bool near(double a, double b, double tolerance) { return std::abs(a - b) <= tolerance; }

struct Edge { uint32_t number, faces[2], vertices[2]; };

/// The straight edge between two points, and its vertices in that order.
Edge between(const FXShape *shape, FXVector a, FXVector b) {
    const FXEdgeTopology *rows = nullptr;
    size_t count = 0;
    check(fx_edge_topology(shape, &rows, &count, &error), "details: edges");
    const auto at = [&](uint32_t vertex, FXVector p) {
        FXVector q{};
        return vertex && fx_vertex_point(shape, vertex, &q, &error) && std::hypot(q.x - p.x, q.y - p.y, q.z - p.z) < 1e-6;
    };
    for (size_t i = 0; i < count; ++i)
        for (int j : {0, 1})
            if (at(rows[i].vertices[j], a) && at(rows[i].vertices[1 - j], b))
                return {uint32_t(i + 1), {rows[i].faces[0], rows[i].faces[1]}, {rows[i].vertices[j], rows[i].vertices[1 - j]}};
    check(false, "details: edge not found");
    return {};
}

/// Area of a flat face, and its outward normal.
double area(const FXShape *shape, uint32_t face, FXVector *normal) {
    FXMesh mesh{};
    check(fx_mesh(shape, 0.02, &mesh, &error), "details: mesh");
    double total = 0;
    for (size_t i = 0; i < mesh.count; i += 3) {
        const auto *p = mesh.vertices + i;
        if (p[0].face + 1 != face) continue;
        const double ux = p[1].x - p[0].x, uy = p[1].y - p[0].y, uz = p[1].z - p[0].z;
        const double vx = p[2].x - p[0].x, vy = p[2].y - p[0].y, vz = p[2].z - p[0].z;
        const double x = uy * vz - uz * vy, y = uz * vx - ux * vz, z = ux * vy - uy * vx, length = std::hypot(x, y, z);
        total += length / 2;
        if (length > 1e-6 && normal) *normal = {x / length, y / length, z / length};
    }
    fx_free_mesh(mesh);
    return total;
}

/// The face of `shape` that looks towards `direction` and its area.
std::pair<uint32_t, double> facing(const FXShape *shape, FXVector direction) {
    for (uint32_t face = 1; face <= 32; ++face) {
        FXVector n{};
        const double size = area(shape, face, &n);
        if (size > 0 && n.x * direction.x + n.y * direction.y + n.z * direction.z > 0.999) return {face, size};
    }
    check(false, "details: face not found");
    return {};
}

/// The radius of a rounding along x, from how much a thin slice lacks.
double radiusAt(const Shape &shape, double x) {
    constexpr double thickness = 0.01;
    auto slab = own(fx_box(thickness, 100, 100, &error));
    FXMeasure m{};
    check(fx_measure(slab.get(), &m, &error), "details: slab");
    auto placed = own(fx_transform(slab.get(), x - (m.min[0] + m.max[0]) / 2, 0, 0, 0, 0, &error));
    auto slice = own(fx_common(shape.get(), placed.get(), &error));
    return std::sqrt(std::max(0.0, 400 - volume(slice) / thickness) / (1 - std::numbers::pi / 4));
}
}

// 60 x 40 x 10: the four walls at 3 degrees leave a top 2d shorter, with d = 10 tan 3.
static void checkDraft() {
    const auto refused = [](FXShape *shape, const char *what) { check(!own(shape) && error.message[0], what); };
    auto box = own(fx_box(60, 40, 10, &error));
    const uint32_t bottom = facing(box.get(), {0, 0, -1}).first, top = facing(box.get(), {0, 0, 1}).first;
    std::vector<uint32_t> walls;
    for (uint32_t face = 1; face <= 6; ++face) if (face != bottom && face != top) walls.push_back(face);
    const double d = 10 * std::tan(3 * std::numbers::pi / 180), inward = 24000 - 1000 * d + 40 * d * d / 3;
    for (uint32_t neutral : {bottom, top}) {
        auto drafted = own(fx_draft_faces(box.get(), neutral, walls.data(), walls.size(), 3, &error));
        check(std::abs(volume(drafted) - inward) < inward * 1e-6, "draft: inward volume");
    }
    auto outward = own(fx_draft_faces(box.get(), bottom, walls.data(), walls.size(), -3, &error));
    check(std::abs(volume(outward) - (24000 + 1000 * d + 40 * d * d / 3)) < 0.03, "draft: outward volume");
    auto one = own(fx_draft_faces(box.get(), bottom, walls.data(), 1, 3, &error));
    check(volume(one) < 24000 && volume(one) > inward, "draft: one wall");

    for (double bad : {0.0, 90.0, 70.0, double(NAN)})
        refused(fx_draft_faces(box.get(), bottom, walls.data(), walls.size(), bad, &error), "draft: bad angle");
    const uint32_t twice[] = {walls[0], walls[0]}, itself[] = {bottom}, parallel[] = {walls[0], top}, missing[] = {9};
    refused(fx_draft_faces(box.get(), bottom, twice, 2, 3, &error), "draft: repeated wall");
    refused(fx_draft_faces(box.get(), bottom, itself, 1, 3, &error), "draft: neutral as wall");
    refused(fx_draft_faces(box.get(), bottom, parallel, 2, 3, &error), "draft: parallel wall");
    refused(fx_draft_faces(box.get(), bottom, missing, 1, 3, &error), "draft: missing wall");
    refused(fx_draft_faces(box.get(), bottom, nullptr, 0, 3, &error), "draft: no walls");
    // A hole narrowed past the apex of its cone.
    auto holed = own(fx_hole(box.get(), 30, 20, 10, 0, &error));
    const uint32_t floor = facing(holed.get(), {0, 0, -1}).first, ceiling = facing(holed.get(), {0, 0, 1}).first;
    std::vector<uint32_t> all;
    for (uint32_t face = 1; face <= 7; ++face) if (face != floor && face != ceiling) all.push_back(face);
    check(own(fx_draft_faces(holed.get(), floor, all.data(), all.size(), 3, &error)) != nullptr, "draft: holed plate");
    refused(fx_draft_faces(holed.get(), floor, all.data(), all.size(), -70, &error), "draft: folded hole");
}

void checkDetails() {
    auto box = own(fx_box(60, 40, 10, &error));
    FXMeasure size{};
    check(fx_measure(box.get(), &size, &error), "details: box");
    const double x0 = size.min[0], y0 = size.min[1], z1 = size.max[2];
    const FXVector start{x0, y0, z1}, end{x0 + 60, y0, z1};
    const Edge edge = between(box.get(), start, end);

    const double lack = 1 - std::numbers::pi / 4;
    for (int reversed : {0, 1}) {
        auto round = own(fx_fillet_linear(box.get(), edge.number, edge.vertices[reversed], 2, 5, &error));
        check(round && !error.message[0], "details: variable fillet");
        check(near(volume(round), 24000 - 780 * lack, 0.05), "details: variable fillet volume");
        for (double at : {0.01, 7.0, 15.0, 30.0, 45.0, 59.99}) {
            const double along = reversed ? 60 - at : at;
            check(near(radiusAt(round, x0 + at), 2 + along / 20, 0.01), "details: radius goes with the length");
        }
    }
    for (double r : {2.0, 3.5, 5.0}) {
        auto round = own(fx_fillet_linear(box.get(), edge.number, edge.vertices[0], r, r, &error));
        auto old = own(fx_edges(box.get(), 0, edge.number, 0, r, &error));
        check(near(volume(round), volume(old), 1e-6) && near(volume(round), 24000 - 60 * r * r * lack, 0.03), "details: equal radii");
    }

    const uint32_t top = facing(box.get(), {0, 0, 1}).first, front = facing(box.get(), {0, -1, 0}).first;
    for (auto [face, a, b, upper, side] : {std::tuple{top, 2.0, 4.0, 2280.0, 360.0}, {top, 4.0, 2.0, 2160.0, 480.0},
                                           std::tuple{front, 2.0, 4.0, 2160.0, 480.0}}) {
        auto bevel = own(fx_chamfer_distances(box.get(), edge.number, face, a, b, &error));
        check(near(volume(bevel), 23760, 0.001), "details: chamfer volume");
        check(near(facing(bevel.get(), {0, 0, 1}).second, upper, 0.01) && near(facing(bevel.get(), {0, -1, 0}).second, side, 0.01),
              "details: each distance on its face");
    }
    for (double d : {2.0, 4.0}) {
        auto bevel = own(fx_chamfer_distances(box.get(), edge.number, top, d, d, &error));
        check(near(volume(bevel), 24000 - 30 * d * d, 0.001), "details: equal distances");
    }
    check(near(volume(own(fx_chamfer_distances(box.get(), edge.number, top, 12, 2, &error))), 23280, 0.001), "details: long on top");

    const auto refused = [&](FXShape *made, const char *name) {
        check(!made && error.message[0], name);
        fx_free_shape(made);
    };
    const uint32_t v = edge.vertices[0];
    refused(fx_chamfer_distances(box.get(), edge.number, top, 2, 12, &error), "details: too long for the side");
    refused(fx_chamfer_distances(box.get(), edge.number, top, 41, 2, &error), "details: too long for the top");
    refused(fx_fillet_linear(box.get(), edge.number, v, 2, 11, &error), "details: radius too big");
    refused(fx_fillet_linear(box.get(), edge.number, v, 11, 2, &error), "details: first radius too big");
    for (double bad : {0.0, 0.0009, 10001.0, double(NAN), double(INFINITY)}) {
        refused(fx_fillet_linear(box.get(), edge.number, v, bad, 2, &error), "details: bad radius");
        refused(fx_chamfer_distances(box.get(), edge.number, top, 2, bad, &error), "details: bad distance");
    }
    refused(fx_fillet_linear(box.get(), 0, v, 2, 3, &error), "details: no edge");
    refused(fx_fillet_linear(box.get(), 13, v, 2, 3, &error), "details: missing edge");
    refused(fx_fillet_linear(box.get(), edge.number, 0, 2, 3, &error), "details: no vertex");
    refused(fx_fillet_linear(box.get(), edge.number, between(box.get(), {x0, y0 + 40, z1}, {x0 + 60, y0 + 40, z1}).vertices[0], 2, 3, &error),
            "details: vertex of another edge");
    refused(fx_chamfer_distances(box.get(), edge.number, facing(box.get(), {0, 0, -1}).first, 2, 3, &error), "details: face elsewhere");
    refused(fx_chamfer_distances(box.get(), edge.number, 7, 2, 3, &error), "details: missing face");
    FXVector point{};
    check(!fx_vertex_point(box.get(), 9, &point, &error) && error.message[0], "details: missing vertex");
    refused(fx_fillet_linear(nullptr, 1, 1, 2, 3, &error), "details: missing shape");

    // A cylinder has two closed rims and a seam.
    auto cylinder = own(fx_cylinder(10, 20, &error));
    const FXEdgeTopology *rows = nullptr;
    size_t count = 0;
    check(fx_edge_topology(cylinder.get(), &rows, &count, &error), "details: cylinder edges");
    for (size_t i = 0; i < count; ++i)
        refused(fx_fillet_linear(cylinder.get(), uint32_t(i + 1), rows[i].vertices[0], 1, 2, &error), "details: rim or seam");

    // With a corner rounded, the top edge carries on into the arc, which is refused for both kinds.
    const Edge corner = between(box.get(), {x0, y0, size.min[2]}, start);
    auto rounded = own(fx_edges(box.get(), 0, corner.number, 0, 5, &error));
    const Edge chain = between(rounded.get(), {x0 + 5, y0, z1}, end);
    refused(fx_fillet_linear(rounded.get(), chain.number, chain.vertices[0], 1, 2, &error), "details: chain fillet");
    refused(fx_chamfer_distances(rounded.get(), chain.number, facing(rounded.get(), {0, 0, 1}).first, 1, 2, &error), "details: chain chamfer");
    checkDraft();
}
