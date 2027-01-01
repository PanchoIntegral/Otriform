#include "otriform.h"
#include <cmath>
#include <filesystem>
#include <iostream>
#include <memory>
#include <numbers>
#include <set>
#include <string>
#include <vector>

void check(bool condition, const char *message);

namespace {
FXError error{};
using Shape = std::unique_ptr<FXShape, decltype(&fx_free_shape)>;
Shape own(FXShape *shape) { return {shape, fx_free_shape}; }

// A clamped spline with uniform knots.
struct Spline {
    std::vector<FXPoint> poles; std::vector<double> knots; std::vector<int> mults; int degree;
    Spline(std::vector<FXPoint> p, int d = 3) : poles(p), degree(d) {
        const int spans = static_cast<int>(poles.size()) - degree;
        for (int i = 0; i <= spans; ++i) { knots.push_back(i); mults.push_back(i && i < spans ? 1 : degree + 1); }
    }
    FXSpline at(size_t side) const { return {side,poles.data(),poles.size(),knots.data(),mults.data(),knots.size(),degree}; }
};

void expect(bool ok, const char *name) {
    if (!ok) std::cerr << "(" << error.message << ") ";
    check(ok, name);
}
void rejected(bool ok, const char *text, const char *name) {
    const bool right = !ok && std::string(error.message).find(text) != std::string::npos;
    if (!right) std::cerr << "expected '" << text << "', got '" << error.message << "' ";
    check(right, name);
}
double volume(const Shape &shape, const char *name) {
    FXMeasure m{};
    expect(shape && fx_measure(shape.get(),&m,&error), name);
    return m.volume;
}
// Every face has exactly one row; returns the roles.
std::multiset<uint32_t> roles(const Shape &shape) {
    const FXOrigin *rows = nullptr; size_t count = 0;
    check(fx_origins(shape.get(),&rows,&count,&error), "spline: origins");
    std::multiset<uint32_t> result;
    for (size_t i = 0; i < count; ++i) {
        check(rows[i].kind == FX_NEW && rows[i].source && rows[i].face == i+1, "spline: every face has a role");
        result.insert(rows[i].source);
    }
    return result;
}
bool near(double a, double b) { return std::abs(a-b) < 1e-6*std::max(1.0,std::abs(b)); }
}

void checkSplines() {
    // Over the side (20,0)-(0,0), a cubic Bezier with both inner poles at height h covers 0.6 * width * h.
    const FXPoint base[] = {{0,0},{20,0}};
    const Spline arch({{20,0},{20,10},{0,10},{0,0}});
    const FXSpline a = arch.at(1);
    const FXLoop dome{base,2,&a,1};
    for (int plane : {0,1,2}) {
        const auto part = own(fx_extrude_region(plane,&dome,1,nullptr,0,2,&error));
        check(near(volume(part,"spline: lens"),240), "spline: exact area");
        check(roles(part) == std::multiset<uint32_t>{1,2,100,101}, "spline: lens roles");
    }
    // One point and one side that returns to it, both ways round, as boundary and as hole.
    const FXPoint start[] = {{30,20}};
    const Spline egg({{30,20},{45,20},{45,40},{15,40},{15,20},{30,20}});
    const Spline back({{30,20},{15,20},{15,40},{45,40},{45,20},{30,20}});
    const FXSpline e = egg.at(0), b = back.at(0);
    const FXLoop round{start,1,&e,1}, reversed{start,1,&b,1};
    expect(fx_validate_region(0,&round,1,nullptr,0,&error), "spline: closed curve");
    const auto solid = own(fx_extrude_region(0,&round,1,nullptr,0,1,&error));
    const double area = volume(solid,"spline: egg");
    check(area > 200 && roles(solid) == std::multiset<uint32_t>{1,2,100}, "spline: closed curve roles");
    check(near(volume(own(fx_extrude_region(0,&reversed,1,nullptr,0,1,&error)),"spline: reversed"),area), "spline: either way round");
    const FXPoint plate[] = {{0,0},{100,0},{100,60},{0,60}};
    for (const auto &hole : {round,reversed}) {
        const FXLoop loops[] = {{plate,4},hole};
        const FXBore bore{80,30,5};
        const auto part = own(fx_extrude_region(0,loops,2,&bore,1,10,&error));
        check(near(volume(part,"spline: hole"),10*(6000-area-25*std::numbers::pi)), "spline: hole volume");
        check(roles(part) == std::multiset<uint32_t>{1,2,100,101,102,103,104,100000}, "spline: hole roles");
        int parents[2];
        check(fx_regions(0,loops,2,nullptr,0,parents,&error) && parents[0] == -1 && parents[1] == 0, "spline: nesting");
        for (double degrees : {90.0,360.0}) {
            const auto turned = own(fx_revolve_region(0,loops,2,nullptr,0,degrees,&error));
            check(volume(turned,"spline: revolve") > 0, "spline: revolved");
            roles(turned);
        }
    }
    // Relief of a spline on a face, and projection of the result says why not.
    const auto box = own(fx_box(100,80,20,&error));
    const Spline bump({{10,0},{10,10},{-10,10},{-10,0}});
    const FXPoint ends[] = {{-10,0},{10,0}};
    const FXSpline bumpSide = bump.at(1);
    const FXLoop relief{ends,2,&bumpSide,1};
    uint32_t top = 0;
    for (uint32_t face = 1; face <= 6 && !top; ++face) {
        FXFrame frame{};
        if (fx_frame(box.get(),face,&frame,&error) && std::abs(frame.origin.z-20) < 1e-6) top = face;
    }
    for (int cut : {0,1}) {
        const auto part = own(fx_relief_region(box.get(),top,&relief,1,nullptr,0,4,cut,&error));
        check(near(volume(part,"spline: relief"),160000+(cut ? -480 : 480)), "spline: relief volume");
    }
    FXProjection projection{};
    bool refused = false;
    for (uint32_t edge = 1; edge <= 3 && !refused; ++edge) {
        if (fx_project(solid.get(),0,edge,0,nullptr,&projection,&error)) fx_free_projection(projection);
        else refused = std::string(error.message).find("spline") != std::string::npos;
    }
    check(refused, "spline: no projection");

    // Smooth join with straight sides is not a self-intersection.
    const FXPoint slot[] = {{0,0},{30,0},{30,20},{0,20}};
    const Spline right({{30,0},{40,0},{40,20},{30,20}}), left({{0,20},{-10,20},{-10,0},{0,0}});
    const FXSpline sides[] = {right.at(1),left.at(3)};
    const FXLoop smooth{slot,4,sides,2};
    expect(fx_validate_region(0,&smooth,1,nullptr,0,&error), "spline: tangent joins");
    // Many knots: a degree 1 spline is the polygon it draws, and a smooth tube obeys Pappus.
    const Spline saw({{200,0},{175,35},{150,15},{125,35},{100,15},{75,35},{50,15},{0,0}},1);
    const FXPoint wide[] = {{0,0},{200,0}};
    const FXSpline c = saw.at(1);
    const FXLoop teeth{wide,2,&c,1};
    check(near(volume(own(fx_extrude_region(0,&teeth,1,nullptr,0,1,&error)),"spline: degree 1"),3937.5), "spline: polyline area");

    // The 128 spline points the sketch allows make 130 poles; the body still measures exactly and meshes whole.
    std::vector<FXPoint> many;
    for (int i = 0; i < 130; ++i) many.push_back({200-200.0*i/129, i == 0 || i == 129 ? 0.0 : 20.0+(i%2 ? 2 : -2)});
    const Spline dense(many);
    const FXSpline d = dense.at(1);
    const FXLoop crowded{wide,2,&d,1};
    const auto slab = own(fx_extrude_region(0,&crowded,1,nullptr,0,1,&error));
    const auto block = own(fx_extrude_region(0,&crowded,1,nullptr,0,2,&error));
    check(near(2*volume(slab,"spline: 128 points"),volume(block,"spline: 128 points")), "spline: 128 points volume");
    FXMesh mesh{};
    expect(fx_mesh(slab.get(),0.05,&mesh,&error), "spline: mesh");
    fx_free_mesh(mesh);

    const auto invalid = [&](const FXLoop &loop, const char *text, const char *name) {
        rejected(fx_validate_region(0,&loop,1,nullptr,0,&error),text,name);
    };
    const auto bad = [&](FXSpline spline, const char *text) { const FXLoop loop{base,2,&spline,1}; invalid(loop,text,"spline: input"); };
    FXSpline broken = a; broken.side = 2; bad(broken,"lado");
    broken = a; broken.degree = 0; bad(broken,"grado");
    broken = a; broken.poles = nullptr; bad(broken,"faltan");
    broken = a; broken.poleCount = 3; bad(broken,"polos");
    broken = a; broken.side = 0; bad(broken,"extremos");
    const double flat[] = {0,0};
    broken = a; broken.knots = flat; bad(broken,"nudos");
    const int loose[] = {3,4};
    broken = a; broken.mults = loose; bad(broken,"multiplicidades");
    const FXSpline twice[] = {a,a};
    invalid({base,2,twice,2},"repetido","spline: repeated side");
    invalid({base,2},"abierto","spline: two points without spline");

    // Self-intersection: a loop in one spline, across a side, folding back, lying on the side.
    const auto cross = [&](std::vector<FXPoint> poles, const char *text) {
        const Spline s(poles);
        const FXPoint p[] = {poles.back(),poles.front()};
        const FXSpline side = s.at(1);
        invalid({p,2,&side,1},text,"spline: self-intersection");
    };
    cross({{20,0},{-20,30},{40,30},{0,0}},"misma");
    cross({{20,0},{20,10},{10,-10},{0,0}},"misma");
    cross({{20,0},{40,0},{-20,0},{0,0}},"retrocede");
    cross({{20,0},{15,0},{5,0},{0,0}},"misma");
    const Spline eight({{0,0},{10,10},{20,-10},{20,10},{10,-10},{0,0}});
    const FXPoint origin[] = {{0,0}};
    const FXSpline eightSide = eight.at(0);
    invalid({origin,1,&eightSide,1},"misma","spline: figure eight");
    // Across and tangent to another contour. The rightmost point of each is x + 12.
    const auto beside = [&](double x, const char *text) {
        const FXPoint at[] = {{x,10},{x,50}};
        const Spline other({{x,10},{x+16,10},{x+16,50},{x,50}});
        const FXSpline side = other.at(0);
        const FXLoop loops[] = {{plate,4},{at,2,&side,1}};
        rejected(fx_validate_region(0,loops,2,nullptr,0,&error),text,"spline: against a contour");
    };
    beside(92,"se cruzan");
    beside(88,"se tocan");

    // Sweeps.
    const FXPoint path[] = {{0,0},{40,0},{60,30}}; // Almost tangent: a corner to mitre.
    const Spline wave({{0,0},{10,15},{30,-15},{40,0}});
    const FXSpline w = wave.at(0);
    const FXLoop curve{path,3,&w,1};
    expect(fx_validate_curve_path(0,&curve,&error), "spline: path");
    for (int plane : {0,1,2}) {
        const auto tube = own(fx_sweep_curve(plane,&curve,1,&error));
        check(volume(tube,"spline: sweep") > 150, "spline: sweep volume");
        check(roles(tube) == std::multiset<uint32_t>{1,2,100,101}, "spline: sweep roles");
    }
    // A smooth path of many spans, against its own length.
    const Spline snake({{0,0},{20,0},{40,15},{60,-15},{80,15},{100,0},{120,0}});
    const FXPoint snakeEnds[] = {{0,0},{120,0}};
    const FXSpline s = snake.at(0);
    const FXLoop winding{snakeEnds,2,&s,1};
    const double thin = volume(own(fx_sweep_curve(0,&winding,0.5,&error)),"spline: long sweep");
    const double thick = volume(own(fx_sweep_curve(0,&winding,1,&error)),"spline: long sweep");
    check(thin > 120*std::numbers::pi/4 && std::abs(thick-4*thin) < 1e-4*thick, "spline: sweep obeys Pappus");
    rejected(bool(own(fx_sweep_curve(0,&curve,8,&error))),"barrido","spline: radius over the curvature");
    const auto sweepOf = [&](std::vector<FXPoint> poles, double radius) {
        const Spline s(poles);
        const FXPoint p[] = {poles.front(),poles.back()};
        const FXSpline side = s.at(0);
        const FXLoop loop{p,2,&side,1};
        return own(fx_sweep_curve(0,&loop,radius,&error));
    };
    // A hairpin whose ends come 2 mm apart, and one path that crosses itself.
    const std::vector<FXPoint> hairpin = {{0,0},{40,-5},{60,0},{60,20},{40,25},{0,2}};
    expect(bool(sweepOf(hairpin,0.5)), "spline: thin hairpin");
    rejected(bool(sweepOf(hairpin,1.5)),"barrido","spline: tube runs into itself");
    rejected(bool(sweepOf({{20,0},{-20,30},{40,30},{0,0}},0.1)),"misma","spline: crossing path");
    const FXPoint elbow[] = {{0,0},{30,0},{30,3}};
    const Spline lead({{0,0},{10,0},{20,0},{30,0}});
    const FXSpline l = lead.at(0);
    const FXLoop bent{elbow,3,&l,1};
    expect(bool(own(fx_sweep_curve(0,&bent,1,&error))), "spline: corner");
    rejected(bool(own(fx_sweep_curve(0,&bent,5,&error))),"","spline: radius longer than a side");
    // The mesh of a sweep is the body.
    const auto meshed = [](const Shape &shape) {
        FXMesh mesh{};
        expect(fx_mesh(shape.get(),0.05,&mesh,&error), "spline: mesh");
        double sum = 0;
        for (size_t i = 0; i+2 < mesh.count; i += 3) {
            const auto &a = mesh.vertices[i], &b = mesh.vertices[i+1], &c = mesh.vertices[i+2];
            sum += (a.x*(double(b.y)*c.z-double(b.z)*c.y) - a.y*(double(b.x)*c.z-double(b.z)*c.x) + a.z*(double(b.x)*c.y-double(b.y)*c.x))/6;
        }
        fx_free_mesh(mesh);
        return sum;
    };
    const auto wavy = own(fx_sweep_curve(0,&winding,3,&error));
    check(std::abs(meshed(wavy)-volume(wavy,"spline: sweep")) < 0.02*volume(wavy,"spline: sweep"), "spline: sweep mesh");

    // Splines survive STEP and B-Rep: same volume, still refused by the shell.
    const Spline teethPoles({{200,0},{175,35},{150,15},{125,35},{100,15},{75,35},{50,15},{0,0}});
    const FXSpline side = teethPoles.at(1);
    const FXPoint span[] = {{0,0},{200,0}};
    const FXLoop knotted{span,2,&side,1};
    const auto folder = std::filesystem::temp_directory_path() / "otriform-splines-test";
    std::filesystem::create_directories(folder);
    const auto step = (folder/"a.step").string(), brep = (folder/"a.brep").string(), split = (folder/"0.brep").string();
    for (int turn : {0,1}) {
        const auto body = own(turn ? fx_revolve_region(1,&knotted,1,nullptr,0,90,&error) : fx_extrude_region(0,&knotted,1,nullptr,0,5,&error));
        const double size = volume(body,"spline: round trip");
        check(fx_has_splines(body.get()) && !own(fx_shell(body.get(),1,0.5,&error)) &&
              std::string(error.message).find("splines") != std::string::npos, "spline: shell refused");
        expect(fx_export(body.get(),step.c_str(),0,0.05,&error), "spline: export STEP");
        const auto read = own(fx_import(step.c_str(),0,&error));
        check(near(volume(read,"spline: STEP"),size) && fx_has_splines(read.get()), "spline: STEP volume");
        expect(fx_export(read.get(),brep.c_str(),2,0.05,&error) && fx_split_step(step.c_str(),folder.string().c_str(),&error) == 1,
               "spline: stored");
        for (const auto &file : {brep,split}) {
            const auto stored = own(fx_import(file.c_str(),1,&error));
            check(near(volume(stored,"spline: B-Rep"),size) && fx_has_splines(stored.get()), "spline: B-Rep volume");
        }
    }
    // Rounding along a closed spline leaves edges that use part of their curve, and seams that STEP reads wrong.
    const Spline blob({{92.278,0},{87.212,9.904},{83.529,19.743},{75.772,27.318},{65.391,30.576},{55.2,27.22},{45.467,25.172},
        {37.369,18.99},{29.54,11.087},{27.238,0},{34.196,-9.392},{37.446,-18.925},{43.794,-28.069},{54.879,-29.042},
        {65.7,-32.328},{73.663,-23.665},{82.444,-18.833},{86.965,-9.814},{92.278,0}});
    const FXPoint first[] = {{92.278,0}};
    const FXSpline rim = blob.at(0);
    const FXLoop closed{first,1,&rim,1};
    const auto plug = own(fx_extrude_region(0,&closed,1,nullptr,0,8,&error));
    const auto rounded = own(fx_edges(plug.get(),3,0,0,0.5,&error));
    expect(bool(rounded), "spline: fillet");
    expect(fx_export(rounded.get(),step.c_str(),0,0.05,&error), "spline: fillet STEP");
    const auto again = own(fx_import(step.c_str(),0,&error));
    expect(bool(again), "spline: fillet read back");
    check(near(volume(again,"spline: fillet again"),volume(rounded,"spline: filleted")) &&
          !std::filesystem::exists(step+".comprobando"), "spline: fillet STEP volume");
    // Here the reader gave the cap as the only solid, with the rest of the body as loose faces.
    const Spline star({{89.88,0},{89.42,12.19},{80.87,20.87},{71.81,28.51},{60,28.09},{49.8,24.61},{35.94,24.06},{28.62,13},
        {33.14,0},{35.18,-10.28},{41.07,-18.93},{46.85,-31.74},{60,-29.33},{70.33,-24.93},{84.63,-24.63},{89.66,-12.29},{89.88,0}});
    const FXPoint tip[] = {{89.88,0}};
    const FXSpline edge = star.at(0);
    const FXLoop pointed{tip,1,&edge,1};
    const auto puck = own(fx_extrude_region(0,&pointed,1,nullptr,0,8,&error));
    const auto eased = own(fx_edges(puck.get(),3,0,0,0.5,&error));
    expect(fx_export(eased.get(),step.c_str(),0,0.05,&error), "spline: star STEP");
    const auto whole = own(fx_import(step.c_str(),0,&error));
    expect(bool(whole), "spline: star read back");
    check(near(volume(whole,"spline: star again"),volume(eased,"spline: eased")), "spline: star STEP volume");
    std::filesystem::remove_all(folder);
    check(!fx_has_splines(box.get()), "spline: a box has none");

    check(!fx_validate_curve_path(0,nullptr,&error) && !fx_sweep_curve(3,&curve,1,&error), "spline: bad arguments");
}
