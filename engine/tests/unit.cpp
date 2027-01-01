#include "otriform.h"
#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <iostream>
#include <limits>
#include <string>
#include <vector>

void check(bool condition, const char *message) {
    if (!condition) {
        std::cerr << message << '\n';
        std::exit(1);
    }
}

void checkOrigins();
void checkSplines();
void checkDetails();

void checkSurface() {
    FXError error{};
    FXMesh mesh{};
    FXVector net[256];
    const auto fill = [&](int rows, int columns, double slope) {
        for (int i = 0; i < rows; ++i) for (int j = 0; j < columns; ++j) net[i*columns+j] = {j*10.0, i*10.0, slope*(i+j)};
    };
    // Flat and inclined coplanar nets, across the degree and size limits.
    for (int rows : {2,3,4,16}) for (int columns : {2,5,16}) for (double slope : {0.0,7.0}) {
        fill(rows,columns,slope);
        auto surface = fx_surface(net,rows,columns,&error);
        check(surface && !error.message[0], "coplanar net");
        check(fx_surface_mesh(surface,0.05,&mesh,&error) && mesh.count && mesh.count%3 == 0 && mesh.lineCount, "surface mesh");
        for (size_t i = 0; i < mesh.count; ++i) {
            const auto &p = mesh.vertices[i];
            check(std::abs(p.z - slope*(p.x+p.y)/10) < 1e-4, "coplanar net must stay flat");
        }
        fx_free_mesh(mesh);
        fx_free_surface(surface);
    }
    fill(4,4,0);
    net[5].z = 10; // Bernstein: peak 10 * (4/9)^2, border unchanged
    auto surface = fx_surface(net,4,4,&error);
    check(surface && fx_surface_mesh(surface,0.01,&mesh,&error), "raised point");
    float peak = 0;
    for (size_t i = 0; i < mesh.count; ++i) peak = std::max(peak,mesh.vertices[i].z);
    check(std::abs(peak - 160.0/81) < 0.05, "raised point height");
    for (size_t i = 0; i < mesh.lineCount; ++i) check(std::abs(mesh.lines[i].z) < 1e-5, "border must not move");
    fx_free_mesh(mesh);
    check(!fx_surface_mesh(surface,0,&mesh,&error) && error.message[0], "zero deflection");
    check(!fx_surface_mesh(surface,0.05,nullptr,&error) && error.message[0], "missing mesh output");
    fx_free_surface(surface);
    fx_free_surface(nullptr);
    check(!fx_surface_mesh(nullptr,0.05,&mesh,&error) && error.message[0], "missing surface");
    check(!fx_surface(nullptr,4,4,&error) && error.message[0], "missing control points");
    for (size_t side : {size_t(0),size_t(1),size_t(17),std::numeric_limits<size_t>::max()})
        check(!fx_surface(net,side,4,&error) && !fx_surface(net,4,side,&error) && error.message[0], "net size");
    for (double bad : {double(NAN),double(INFINITY),-double(INFINITY),10001.0}) for (double FXVector::*axis : {&FXVector::x,&FXVector::y,&FXVector::z}) {
        fill(4,4,0);
        net[10].*axis = bad;
        check(!fx_surface(net,4,4,&error) && error.message[0], "invalid coordinate");
    }
    for (auto &p : net) p = {1,2,3};
    check(!fx_surface(net,4,4,&error) && error.message[0], "coincident points");
    for (int i = 0; i < 16; ++i) net[i] = {i*1.0,i*2.0,i*3.0};
    check(!fx_surface(net,4,4,&error) && error.message[0], "collinear points");
    fill(4,4,0);
    std::copy(net,net+4,net+4);
    check(!fx_surface(net,4,4,&error) && error.message[0], "repeated row");
}

// Every arc of a chain must lie on a circle of the given radius and center.
void checkArcs(const FXProjection &p, double u, double v, double radius) {
    for (size_t c = 0; c < p.chainCount; ++c) {
        const auto chain = p.chains[c];
        for (size_t i = 0; i + (chain.closed ? 0 : 1) < chain.count; ++i) {
            const auto a = p.points[chain.start+i], b = p.points[chain.start+(i+1)%chain.count];
            if (!a.bulge) continue;
            check(std::abs(a.bulge) <= 1, "bulge limit");
            const double mu = (a.u+b.u+(b.v-a.v)*a.bulge)/2, mv = (a.v+b.v-(b.u-a.u)*a.bulge)/2;
            check(std::abs(std::hypot(mu-u, mv-v)-radius) < 1e-6, "arc on its circle");
        }
    }
}

void checkProjection() {
    FXError error{};
    FXProjection p{};
    const auto near = [](double a, double b) { return std::abs(a-b) < 1e-6; };
    const auto faces = [&](const FXShape *shape) {
        FXMesh mesh{};
        check(fx_mesh(shape,0.1,&mesh,&error), "mesh");
        const uint32_t count = mesh.vertices[mesh.count-1].face + 1;
        fx_free_mesh(mesh);
        return count;
    };
    const auto edges = [&](const FXShape *shape) {
        const FXEdgeTopology *rows = nullptr; size_t count = 0;
        check(fx_edge_topology(shape,&rows,&count,&error), "topology");
        return static_cast<uint32_t>(count);
    };

    // Box faces (1 z min ... 6 y max): flat ones keep four corners, side ones are one segment.
    for (double width : {100.0, 150.0}) {
        auto box = fx_box(width,60,10,&error);
        int flat = 0, side = 0;
        uint32_t top = 0;
        for (uint32_t face = 1; face <= 6; ++face) {
            check(fx_project(box,face,0,0,nullptr,&p,&error) && p.chainCount == 1 && !p.circleCount, "box face");
            if (p.chains[0].closed) { ++flat; top = face; check(p.chains[0].count == 4, "four corners"); }
            else { ++side; check(p.chains[0].count == 2 && p.points[0].u <= p.points[1].u + 1e-9, "end-on face"); }
            fx_free_projection(p);
        }
        check(flat == 2 && side == 4, "box faces");
        int ends = 0;
        for (uint32_t edge = 1; edge <= edges(box); ++edge) {
            check(fx_project(box,0,edge,0,nullptr,&p,&error) && p.chainCount == 1 && !p.chains[0].closed, "box edge");
            ends += p.chains[0].count == 1;
            fx_free_projection(p);
        }
        check(ends == 4, "edges seen end-on");
        // The face frame gives the coordinates that fx_relief uses: centred on the face.
        FXFrame frame{};
        check(fx_frame(box,top,&frame,&error) && fx_project(box,top,0,0,&frame,&p,&error), "face frame");
        for (size_t i = 0; i < p.chains[0].count; ++i)
            check(near(std::abs(p.points[i].u),width/2) && near(std::abs(p.points[i].v),30), "frame coordinates");
        fx_free_projection(p);
        fx_free_shape(box);
    }

    auto cylinder = fx_cylinder(5,20,&error);
    int circles = 0, segments = 0;
    for (uint32_t face = 1; face <= 3; ++face) {
        check(fx_project(cylinder,face,0,0,nullptr,&p,&error) && !p.chainCount, "cylinder on XY");
        circles += static_cast<int>(p.circleCount);
        check(near(p.circles[0].u,0) && near(p.circles[0].radius,5), "circle");
        fx_free_projection(p);
        for (int plane : {1,2}) {
            check(fx_project(cylinder,face,0,plane,nullptr,&p,&error) && !p.circleCount, "cylinder on a side plane");
            for (size_t c = 0; c < p.chainCount; ++c, ++segments)
                check(p.chains[c].count == 2 && near(p.points[p.chains[c].start].u,-5) && near(p.points[p.chains[c].start+1].u,5), "diameter");
            fx_free_projection(p);
        }
    }
    check(circles == 4 && segments == 8, "cylinder boundaries without seams");

    // Three quarters of a disc: its arc is split, on every plane and from both sides.
    auto corner = fx_box(10,10,30,&error);
    auto cut = fx_cut(cylinder,corner,&error);
    check(cut, "notched cylinder");
    for (int tilt = 0; tilt < 3; ++tilt) {
        auto turned = fx_transform(cut,0,0,0,0,tilt == 0 ? 0 : tilt == 1 ? 90 : 180,&error);
        const int plane = tilt == 1 ? 1 : 0;
        int sectors = 0;
        for (uint32_t face = 1; face <= faces(turned); ++face) {
            if (!fx_project(turned,face,0,plane,nullptr,&p,&error)) continue;
            check(p.chainCount == 1, "one loop");
            // A cap has two straight sides meeting at the center of the disc; the wall has arcs only, or end-on lines.
            for (size_t i = 0; p.chains[0].closed && i < p.chains[0].count; ++i) {
                const auto corner = p.points[i], before = p.points[(i+p.chains[0].count-1)%p.chains[0].count];
                if (corner.bulge || before.bulge) continue;
                check(p.chains[0].count == 4, "split arc and two radii");
                checkArcs(p,corner.u,corner.v,5);
                ++sectors;
            }
            fx_free_projection(p);
        }
        check(sectors == 2, "notched caps");
        fx_free_shape(turned);
    }

    // A plate with a hole: boundary first, then the hole as a circle.
    auto plate = fx_box(40,30,5,&error);
    auto drilled = fx_hole(plate,20,15,8,0,&error);
    int holed = 0;
    for (uint32_t face = 1; face <= faces(drilled); ++face) {
        if (!fx_project(drilled,face,0,0,nullptr,&p,&error)) continue;
        if (p.circleCount == 1 && p.chainCount == 1) { ++holed; check(p.chains[0].count == 4 && near(p.circles[0].u,20), "hole"); }
        fx_free_projection(p);
    }
    check(holed == 2, "drilled faces");

    // A quarter arc comes in halves too, and every point and circle says which edge it is from.
    auto quarter = fx_box(30,30,30,&error);
    auto sector = fx_common(cylinder,quarter,&error);
    for (uint32_t face = 1; face <= faces(sector); ++face) {
        if (!fx_project(sector,face,0,0,nullptr,&p,&error)) continue;
        if (p.chainCount == 1 && p.chains[0].closed && p.chains[0].count == 4) {
            std::vector<int> leaving(4);
            for (size_t i = 0; i < p.sourceCount; ++i) {
                check(p.sources[i].item < 4 && p.sources[i].edge >= 1 && p.sources[i].edge <= edges(sector), "source row");
                leaving[p.sources[i].item] += p.sources[i].role == FX_LEAVES;
            }
            check(p.sourceCount == 8 && leaving == std::vector<int>(4,1), "one side leaves each point");
        }
        fx_free_projection(p);
    }
    fx_free_shape(quarter); fx_free_shape(sector);

    // What cannot stay exact is an error, and leaves nothing to release.
    auto tilted = fx_transform(cylinder,0,0,0,0,30,&error);
    auto ellipse = fx_ellipse(0,0,0,10,5,3,&error);
    for (const FXShape *shape : {tilted, ellipse}) {
        int refused = 0;
        for (uint32_t edge = 1; edge <= edges(shape); ++edge) {
            if (fx_project(shape,0,edge,0,nullptr,&p,&error)) { fx_free_projection(p); continue; }
            check(std::string(error.message).find("elipse") != std::string::npos && !p.points && !p.chains, "refused curve");
            ++refused;
        }
        check(refused == 2, "two curved edges");
    }
    check(!fx_project(plate,0,0,0,nullptr,&p,&error) && error.message[0], "nothing selected");
    check(!fx_project(plate,7,0,0,nullptr,&p,&error), "missing face");
    check(!fx_project(plate,0,13,0,nullptr,&p,&error), "missing edge");
    check(!fx_project(plate,1,0,3,nullptr,&p,&error), "invalid plane for projection");
    const FXFrame flat{};
    check(!fx_project(plate,1,0,0,&flat,&p,&error), "invalid frame");
    check(!fx_project(nullptr,1,0,0,nullptr,&p,&error) && !fx_project(plate,1,0,0,nullptr,nullptr,&error), "missing arguments");
    for (auto shape : {cylinder, corner, cut, plate, drilled, tilted, ellipse}) fx_free_shape(shape);
}

int main() {
    checkProjection();
    checkSurface();
    checkOrigins();
    checkSplines();
    checkDetails();
    FXError error{};
    const FXPoint path[] = {{0,0,0}, {1,0,0}};
    check(!fx_validate_path(0,path,1,&error) && error.message[0], "short path");
    check(fx_validate_path(0,path,2,&error) && !error.message[0], "valid path clears error");
    check(!fx_validate_path(3,path,2,&error), "invalid plane");
    check(!fx_validate_path(0,nullptr,2,nullptr), "missing path without error buffer");

    FXPoint arc[] = {{0,0,1}, {10,0,0}};
    check(fx_validate_path(0,arc,2,&error), "semicircle");
    arc[0].bulge = 1.01;
    check(!fx_validate_path(0,arc,2,&error), "excessive bulge");
    arc[0].bulge = std::numeric_limits<double>::infinity();
    check(!fx_validate_path(0,arc,2,&error), "non-finite bulge");

    FXMeasure measure{};
    check(!fx_measure(nullptr,&measure,&error) && error.message[0], "missing shape");
    check(!fx_box(0.0009,1,1,&error), "below minimum dimension");
    check(!fx_box(1,10001,1,&error), "above maximum dimension");
    auto box = fx_box(0.001,1,10000,&error);
    check(box && !error.message[0], "inclusive dimension limits");
    check(!fx_measure(box,nullptr,&error), "missing measurement output");
    fx_free_shape(box);
}
