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

// A 60 x 40 x 5 base: a 40 long, 2 thick and 10 tall wall on top adds 800.
static void checkRib() {
    FXError error{};
    const auto refused = [&](FXShape *shape, const char *what) { check(!own(shape) && error.message[0], what); };
    auto base = own(fx_box(60, 40, 5, &error));
    const uint32_t top = facing(base.get(), {0, 0, 1}).first;
    FXFrame frame{};
    check(fx_frame(base.get(), top, &frame, &error), "rib: frame");
    // Path in the frame of the face, given by points of the world.
    const auto at = [&](double x, double y) {
        const double dx = x - frame.origin.x, dy = y - frame.origin.y;
        return FXPoint{dx * frame.u.x + dy * frame.u.y, dx * frame.v.x + dy * frame.v.y, 0};
    };
    const auto rib = [&](const FXShape *body, uint32_t face, std::vector<FXPoint> points, double thickness, int side,
                         int reversed, double height) {
        const FXLoop path{points.data(), points.size(), nullptr, 0};
        return fx_rib(body, face, &path, thickness, side, reversed, height, &error);
    };
    FXMeasure size{};
    check(fx_measure(base.get(), &size, &error), "rib: base");
    const double left = size.min[0], front = size.min[1];
    const std::vector<FXPoint> line{at(left + 10, front + 20), at(left + 50, front + 20)};
    for (auto [thickness, side, expected] : {std::tuple{2.0, 0, 12800.0}, {3.0, 0, 13200.0}, {2.0, 1, 12800.0}, {2.0, -1, 12800.0}}) {
        auto made = own(rib(base.get(), top, line, thickness, side, 0, 10));
        check(made && std::abs(volume(made) - expected) < 0.01, "rib: volume on the base");
    }
    // A second one across the first counts the crossing once.
    auto first = own(rib(base.get(), top, line, 2, 0, 0, 10));
    uint32_t again = 0;
    {
        FXMesh mesh{};
        check(fx_mesh(first.get(), 0.02, &mesh, &error), "rib: mesh");
        for (size_t i = 0; i < mesh.count; i += 3)
            if (std::abs(mesh.vertices[i].z - size.max[2]) < 1e-4 && std::abs(mesh.vertices[i + 1].z - size.max[2]) < 1e-4
                && std::abs(mesh.vertices[i + 2].z - size.max[2]) < 1e-4) again = mesh.vertices[i].face + 1;
        fx_free_mesh(mesh);
    }
    check(fx_frame(first.get(), again, &frame, &error), "rib: frame again");
    auto crossed = own(rib(first.get(), again, {at(left + 30, front + 5), at(left + 30, front + 35)}, 2, 0, 0, 10));
    check(crossed && std::abs(volume(crossed) - (12800 + 30 * 2 * 10 - 2 * 2 * 10)) < 0.01, "rib: crossing ribs");
    check(fx_frame(base.get(), top, &frame, &error), "rib: frame back");
    refused(rib(base.get(), top, line, 2, 0, 0, 0), "rib: nothing above to stop it");
    refused(rib(base.get(), top, line, 2, 0, 1, 3), "rib: inside the material");
    refused(rib(base.get(), top, line, 2, 0, 1, 0), "rib: starts inside");
    refused(rib(base.get(), top, {at(left + 70, front + 20), at(left + 90, front + 20)}, 2, 0, 0, 10), "rib: outside the part");
    refused(rib(base.get(), top, {at(left + 10, front - 1), at(left + 50, front - 1)}, 2, 0, 0, 10), "rib: only an edge");
    refused(rib(base.get(), top, {at(left + 10, front + 20)}, 2, 0, 0, 10), "rib: one point");
    refused(rib(base.get(), top, {at(left + 10, front + 10), at(left + 40, front + 30), at(left + 40, front + 10), at(left + 10, front + 30)},
                2, 0, 0, 10), "rib: crossing path");
    refused(rib(base.get(), top, {at(left + 10, front + 20), at(left + 40, front + 20), at(left + 40, front + 21), at(left + 10, front + 21)},
                6, 0, 0, 10), "rib: folds over itself");
    for (double bad : {0.0, -1.0, 20000.0})
        refused(rib(base.get(), top, line, bad, 0, 0, 10), "rib: bad thickness");
    refused(rib(base.get(), 9, line, 2, 0, 0, 10), "rib: missing face");

    // An open tray: a wall drawn on the rim grows down to the floor, and moves with it.
    for (double depth : {8.0, 12.0}) {
        auto block = own(fx_box(60, 40, depth + 2, &error));
        auto tray = own(fx_shell(block.get(), facing(block.get(), {0, 0, 1}).first, 2, &error));
        uint32_t lip = 0;
        double highest = -1e9;
        FXMesh mesh{};
        check(fx_mesh(tray.get(), 0.02, &mesh, &error), "rib: mesh");
        for (size_t i = 0; i < mesh.count; ++i) highest = std::max<double>(highest, mesh.vertices[i].z);
        for (size_t i = 0; i < mesh.count; i += 3)
            if (std::abs(mesh.vertices[i].z - highest) < 1e-4 && std::abs(mesh.vertices[i + 1].z - highest) < 1e-4
                && std::abs(mesh.vertices[i + 2].z - highest) < 1e-4) lip = mesh.vertices[i].face + 1;
        fx_free_mesh(mesh);
        check(fx_frame(tray.get(), lip, &frame, &error), "rib: rim frame");
        FXMeasure outer{};
        check(fx_measure(tray.get(), &outer, &error), "rib: tray");
        const double x = outer.min[0], middle = (outer.min[1] + outer.max[1]) / 2;
        // From wall to wall, both ends inside them.
        auto made = own(rib(tray.get(), lip, {at(x + 1, middle), at(x + 59, middle)}, 2, 0, 1, 0));
        check(made && std::abs(volume(made) - (volume(tray) + 56 * 2 * depth)) < 0.01, "rib: down to the floor");
    }
}

// The tools of the repeated operations and the motions along a path.
static void checkRepeat() {
    FXError error{};
    auto plate = own(fx_box(100, 60, 10, &error));
    FXMeasure m{};
    check(fx_measure(plate.get(), &m, &error), "repeat: plate");
    auto tool = own(fx_hole_tool(plate.get(), (m.min[0] + m.max[0]) / 2, (m.min[1] + m.max[1]) / 2, 6, 0, &error));
    double shared = 0;
    check(tool && fx_overlap(tool.get(), plate.get(), &shared, &error) && std::abs(shared - 90 * std::numbers::pi) < 0.01,
          "repeat: hole tool");
    const double shift[12] = {1, 0, 0, 20, 0, 1, 0, 0, 0, 0, 1, 0};
    auto moved = own(fx_move(tool.get(), shift, &error));
    FXMeasure a{}, b{};
    check(moved && fx_measure(tool.get(), &a, &error) && fx_measure(moved.get(), &b, &error)
          && std::abs(b.min[0] - a.min[0] - 20) < 1e-6, "repeat: moved");
    // A quarter turn: following it turns the last copy by 90 degrees.
    const FXPoint arc[] = {{0, 0, std::tan(std::numbers::pi / 8)}, {10, 10, 0}};
    const FXLoop path{arc, 2, nullptr, 0};
    double out[36];
    check(fx_path_motions(0, &path, 0, 3, 0, 1, out, &error), "repeat: motions");
    check(std::abs(out[0] - 1) < 1e-9 && std::abs(out[3]) < 1e-9 && std::abs(out[24]) < 1e-6 && std::abs(out[28] - 1) < 1e-6,
          "repeat: follows the path");
    check(std::abs(out[27] - 10) < 1e-6 && std::abs(out[31] - 10) < 1e-6, "repeat: ends at the end");
    check(fx_path_motions(0, &path, 0, 3, 0, 0, out, &error) && std::abs(out[24] - 1) < 1e-9, "repeat: fixed");
    check(!fx_path_motions(0, &path, 0, 1, 0, 0, out, &error), "repeat: one instance");
    // Up, then across: places by length in space, and the turn goes with the corner.
    const FXVector corners[] = {{0, 0, 0}, {0, 0, 10}, {10, 0, 10}};
    const FXPath3 space{corners, 3, nullptr, 0};
    check(fx_path3_motions(&space, 3, 0, 0, out, &error) && std::abs(out[23] - 10) < 1e-6 && std::abs(out[27] - 10) < 1e-6
          && std::abs(out[35] - 10) < 1e-6, "repeat: path in space");
    check(fx_path3_motions(&space, 3, 0, 1, out, &error) && std::abs(out[24]) < 1e-6 && std::abs(out[26] - 1) < 1e-6,
          "repeat: follows it");
}

// A section along a path and a solid through three squares, with and without guides.
static void checkFreeform() {
    FXError error{};
    const auto volume = [&](const auto &shape) {
        FXMeasure m{};
        if (!shape || !fx_measure(shape.get(), &m, &error)) { std::fprintf(stderr, "freeform: %s\n", error.message); return -1.0; }
        return m.volume;
    };
    const FXPoint rect[] = {{0, 0, 0}, {8, 0, 0}, {8, 5, 0}, {0, 5, 0}};
    FXSection section{{{0, 0, 0}, {0, 1, 0}, {0, 0, 1}}, {rect, 4, nullptr, 0}, {0, 0, 0}, 0, -1, 0};
    const FXVector straight[] = {{0, 0, 0}, {100, 0, 0}};
    const FXPath3 line{straight, 2, nullptr, 0};
    FXRoute path{0, nullptr, &line};
    check(std::abs(volume(own(fx_profile_sweep(&section, &path, &error))) - 4000) < 0.001, "freeform: straight sweep");
    const FXVector poles[] = {{0, 0, 0}, {30, 0, 0}, {60, 20, 10}, {90, 20, 30}};
    const double knots[] = {0, 1};
    const int mults[] = {4, 4};
    const FXSpline3 bend{0, poles, 4, knots, mults, 2, 3};
    const FXVector ends[] = {poles[0], poles[3]};
    const FXPath3 curved{ends, 2, &bend, 1};
    path.space = &curved;
    // Area by length: longer than the chord (97 mm) and shorter than the control polygon (104 mm).
    const double swept = volume(own(fx_profile_sweep(&section, &path, &error)));
    check(swept > 40 * 97 && swept < 40 * 104, "freeform: spline sweep");
    section.frame = {{0, 0, 0}, {1, 0, 0}, {0, 1, 0}};
    path.space = &line;
    check(!fx_profile_sweep(&section, &path, &error), "freeform: section along the path");

    std::vector<std::vector<FXPoint>> squares;
    std::vector<FXSection> sections;
    for (int i = 0; i < 3; ++i) {
        const double h = 5 + 2.5 * i;
        squares.push_back({{-h, -h, 0}, {h, -h, 0}, {h, h, 0}, {-h, h, 0}});
    }
    for (int i = 0; i < 3; ++i)
        sections.push_back({{{0, 0, 15.0 * i}, {1, 0, 0}, {0, 1, 0}}, {squares[i].data(), 4, nullptr, 0}, {0, 0, 0}, 0, -1, 0});
    check(std::abs(volume(own(fx_guided_loft(sections.data(), 3, nullptr, 0, &error))) - 7000) < 100, "freeform: plain loft");
    std::vector<std::vector<FXVector>> corners;
    for (auto [x, y] : {std::pair{-1, -1}, {1, -1}, {1, 1}, {-1, 1}})
        corners.push_back({{5.0 * x, 5.0 * y, 0}, {7.5 * x, 7.5 * y, 15}, {10.0 * x, 10.0 * y, 30}});
    std::vector<FXPath3> paths;
    for (const auto &c : corners) paths.push_back({c.data(), c.size(), nullptr, 0});
    std::vector<FXRoute> guides;
    for (const auto &p : paths) guides.push_back({0, nullptr, &p});
    check(std::abs(volume(own(fx_guided_loft(sections.data(), 3, guides.data(), 4, &error))) - 7000) < 0.01, "freeform: four guides");
    check(std::abs(volume(own(fx_guided_loft(sections.data(), 3, guides.data(), 1, &error))) - 7000) < 0.5, "freeform: one guide");

    // The same crossings with a bulge between them: the surface changes and holds the guide.
    const FXVector bulged[] = {{5, 5, 0}, {8, 8, 7.5}, {7.5, 7.5, 15}, {10, 10, 30}};
    const FXPath3 bulge{bulged, 4, nullptr, 0};
    auto moved = guides;
    moved[2].space = &bulge;
    auto swollen = own(fx_guided_loft(sections.data(), 3, moved.data(), 4, &error));
    check(volume(swollen) > 7010, "freeform: a moved guide");
    // A cube of 0.002 mm round each point of the guide straddles the surface: it is within 0.001 mm of it.
    for (int i = 0; i + 1 < 4; ++i) {
        const FXVector a = bulged[i], b = bulged[i + 1];
        auto dot = own(fx_box(0.002, 0.002, 0.002, &error));
        FXMeasure m{};
        check(dot && fx_measure(dot.get(), &m, &error), "freeform: dot");
        const double shift[12] = {1, 0, 0, (a.x + b.x) / 2 - (m.min[0] + m.max[0]) / 2, 0, 1, 0, (a.y + b.y) / 2 - (m.min[1] + m.max[1]) / 2,
                                  0, 0, 1, (a.z + b.z) / 2 - (m.min[2] + m.max[2]) / 2};
        auto at = own(fx_move(dot.get(), shift, &error));
        double shared = 0;
        check(at && fx_overlap(at.get(), swollen.get(), &shared, &error) && shared > 1e-10 && shared < 7.9e-9, "freeform: guide on the surface");
    }
    const FXVector away[] = {{20, 20, 0}, {30, 30, 30}};
    const FXPath3 missing{away, 2, nullptr, 0};
    const FXRoute wrong{0, nullptr, &missing};
    check(!fx_guided_loft(sections.data(), 3, &wrong, 1, &error), "freeform: guide that misses");
    const FXVector twice[] = {{5, 5, 0}, {-5, -5, 0.0001}, {7.5, 7.5, 15}, {10, 10, 30}};
    const FXPath3 again{twice, 4, nullptr, 0};
    const FXRoute back{0, nullptr, &again};
    check(!fx_guided_loft(sections.data(), 3, &back, 1, &error), "freeform: guide that crosses twice");
    const FXVector knot[] = {{0, 0, 0}, {20, 0, 0}, {20, 10, 0}, {10, -10, 0}};
    const FXPath3 crossing{knot, 4, nullptr, 0};
    path.space = &crossing;
    section.frame = {{0, 0, 0}, {0, 1, 0}, {0, 0, 1}};
    check(!fx_profile_sweep(&section, &path, &error), "freeform: path that crosses itself");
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
    checkRib();
    checkRepeat();
    checkFreeform();
}
