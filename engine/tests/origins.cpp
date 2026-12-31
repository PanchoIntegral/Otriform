#include "otriform.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <functional>
#include <iostream>
#include <iterator>
#include <map>
#include <memory>
#include <numbers>
#include <set>
#include <string>
#include <tuple>
#include <unistd.h>
#include <vector>

void check(bool condition, const char *message);

namespace {
using Shape = std::unique_ptr<FXShape, decltype(&fx_free_shape)>;
using Vec = std::array<double,3>;
using Row = std::array<uint32_t,3>; // kind, input, source
using Place = std::function<Vec(Vec)>;
FXError error{};
Shape own(FXShape *shape) { return {shape,fx_free_shape}; }
Vec operator-(Vec a, Vec b) { return {a[0]-b[0],a[1]-b[1],a[2]-b[2]}; }
double dot(Vec a, Vec b) { return a[0]*b[0]+a[1]*b[1]+a[2]*b[2]; }
Vec cross(Vec a, Vec b) { return {a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0]}; }

struct Triangle { Vec p[3], n; };
struct Face {
    std::vector<Triangle> triangles;
    std::vector<Row> rows;
    bool flat = true;
    bool has(Row row) const { return std::count(rows.begin(),rows.end(),row) == 1; }
    // Coplanar with p, facing the same way.
    bool on(Vec p, Vec n) const { return flat && dot(triangles[0].n,n) > 0.999 && std::abs(dot(triangles[0].p[0]-p,n)) < 1e-3; }
    // Any normal when n is null.
    bool contains(Vec q, Vec n) const {
        const double reach = flat ? 1e-3 : 0.05;
        return std::any_of(triangles.begin(),triangles.end(),[&](const Triangle &t) {
            if ((dot(n,n) && dot(t.n,n) < 0.95) || std::abs(dot(q-t.p[0],t.n)) > reach) return false;
            for (int i=0; i<3; ++i) if (dot(cross(t.p[(i+1)%3]-t.p[i],q-t.p[i]),t.n) < -1e-3) return false;
            return true;
        });
    }
};

// Geometry from the mesh, so that origins are checked against something they do not come from.
std::vector<Face> faces(const FXShape *shape, const Place &place = [](Vec p) { return p; }, bool flip = false) {
    FXMesh mesh{};
    check(shape && fx_mesh(shape,0.02,&mesh,&error),"origins: mesh");
    std::vector<Face> result(mesh.vertices[mesh.count-1].face+1);
    for (size_t i=0; i<mesh.count; i+=3) {
        Triangle t;
        for (int j=0; j<3; ++j) t.p[j] = place({mesh.vertices[i+j].x,mesh.vertices[i+j].y,mesh.vertices[i+j].z});
        if (flip) std::swap(t.p[1],t.p[2]);
        t.n = cross(t.p[1]-t.p[0],t.p[2]-t.p[0]);
        const double length = std::sqrt(dot(t.n,t.n));
        if (length < 1e-6) continue;
        for (auto &x : t.n) x /= length;
        result[mesh.vertices[i].face].triangles.push_back(t);
    }
    fx_free_mesh(mesh);
    for (auto &face : result) for (const auto &t : face.triangles) if (dot(t.n,face.triangles[0].n) < 1-1e-5) face.flat = false;
    const FXOrigin *rows = nullptr;
    size_t count = 0;
    check(fx_origins(shape,&rows,&count,&error) && !error.message[0],"origins: query");
    for (size_t i=0; i<count; ++i) {
        check(rows[i].face >= 1 && rows[i].face <= result.size() && (!i || rows[i-1].face <= rows[i].face),"origins: sorted by valid face");
        result[rows[i].face-1].rows.push_back({rows[i].kind,rows[i].input,rows[i].source});
    }
    return result;
}

// Every face has origins, kept faces lie on their source and missing input faces are really gone.
std::vector<Face> audit(const char *what, const FXShape *shape, std::vector<std::vector<Face>> inputs = {}, bool uniqueRoles = true) {
    const auto need = [&](bool condition, const char *why) {
        if (!condition) std::cerr << "origins: " << what << ": " << error.message << ' ';
        check(condition,why);
    };
    need(shape,"no result");
    const auto result = faces(shape);
    std::set<uint32_t> roles;
    std::set<std::pair<uint32_t,uint32_t>> kept;
    for (const auto &face : result) {
        need(!face.rows.empty(),"face without origin");
        for (auto [kind,input,source] : face.rows) {
            if (kind == FX_NEW) {
                need(!input && source,"new face without a role");
                need(roles.insert(source).second || !uniqueRoles,"repeated role");
                continue;
            }
            need((kind == FX_KEPT || kind == FX_GENERATED) && input >= 1 && input <= inputs.size() &&
                 source >= 1 && source <= inputs[input-1].size(),"origin out of range");
            if (kind != FX_KEPT) continue;
            kept.insert({input,source});
            const auto &from = inputs[input-1][source-1];
            need(from.flat == face.flat,"kept face changed its surface");
            if (from.flat) for (const auto &t : face.triangles) for (auto p : t.p)
                need(std::abs(dot(p-from.triangles[0].p[0],from.triangles[0].n)) < 1e-3,"kept face left its plane");
        }
    }
    for (size_t input=1; input<=inputs.size(); ++input) for (size_t source=1; source<=inputs[input-1].size(); ++source) {
        if (kept.contains({input,source})) continue;
        const auto &gone = inputs[input-1][source-1];
        for (const auto &face : result) for (const auto &t : face.triangles) {
            const Vec middle{(t.p[0][0]+t.p[1][0]+t.p[2][0])/3,(t.p[0][1]+t.p[1][1]+t.p[2][1])/3,(t.p[0][2]+t.p[1][2]+t.p[2][2])/3};
            need(face.flat != gone.flat || !gone.contains(middle,t.n),"missing face is still there");
        }
    }
    return result;
}

// Number of the only flat face on that plane.
uint32_t flat(const std::vector<Face> &all, Vec p, Vec n) {
    uint32_t found = 0;
    for (size_t i=0; i<all.size(); ++i) if (all[i].on(p,n)) { check(!found,"origins: two faces on a plane"); found = i+1; }
    check(found,"origins: no face on a plane");
    return found;
}
size_t count(const std::vector<Face> &all, Row row) {
    return std::count_if(all.begin(),all.end(),[&](const Face &face) { return face.has(row); });
}
// Role of the face around a point of its surface.
uint32_t role(const std::vector<Face> &all, Vec p, Vec n) {
    for (const auto &face : all) if (face.contains(p,n)) { check(face.rows.size() == 1 && face.rows[0][0] == FX_NEW,"origins: one role"); return face.rows[0][2]; }
    check(false,"origins: no face at a point");
    return 0;
}

struct Edge { Vec a, b; FXEdgeTopology sides; };
std::vector<Edge> edges(const FXShape *shape, size_t faceCount) {
    const FXEdgeTopology *rows = nullptr;
    size_t count = 0;
    check(fx_edge_topology(shape,&rows,&count,&error) && count,"edge topology");
    std::vector<Edge> result(count);
    for (size_t i=0; i<count; ++i) {
        result[i].sides = rows[i];
        check(rows[i].faces[0] && rows[i].faces[0] <= faceCount && rows[i].faces[1] && rows[i].faces[1] <= faceCount,"edge faces");
    }
    FXMesh mesh{};
    check(fx_mesh(shape,0.02,&mesh,&error),"edge mesh");
    std::vector<bool> seen(count);
    for (size_t i=0; i<mesh.lineCount; ++i) {
        const auto &p = mesh.lines[i];
        check(p.face >= 1 && p.face <= count,"mesh edge number");
        auto &edge = result[p.face-1];
        if (!seen[p.face-1]) edge.a = {p.x,p.y,p.z};
        seen[p.face-1] = true;
        edge.b = {p.x,p.y,p.z};
    }
    fx_free_mesh(mesh);
    return result;
}
uint32_t vertical(const std::vector<Edge> &all, double x, double y) {
    for (size_t i=0; i<all.size(); ++i)
        if (std::hypot(all[i].a[0]-x,all[i].a[1]-y) < 1e-4 && std::hypot(all[i].b[0]-x,all[i].b[1]-y) < 1e-4 && std::abs(all[i].a[2]-all[i].b[2]) > 1) return i+1;
    check(false,"vertical edge");
    return 0;
}
std::set<Row> neighbours(const std::vector<Face> &all, const Edge &edge) {
    std::set<Row> result;
    for (auto face : edge.sides.faces) {
        const auto &rows = all[face-1].rows;
        check(rows.size() == 1,"one origin on each side of the edge");
        result.insert(rows[0]);
    }
    return result;
}

const Vec X{1,0,0}, Y{0,1,0}, Z{0,0,1}, x{-1,0,0}, y{0,-1,0}, z{0,0,-1};

void primitives() {
    for (double k : {1.0,2.5}) {
        auto box = own(fx_box(60*k,40,10/k,&error));
        const auto all = audit("box",box.get());
        check(role(all,{5,5,0},z) == 1 && role(all,{5,5,10/k},Z) == 2 && role(all,{0,5,1},x) == 3 &&
              role(all,{60*k,5,1},X) == 4 && role(all,{5,0,1},y) == 5 && role(all,{5,40,1},Y) == 6,"box roles");
        auto cylinder = own(fx_cylinder(5*k,10,&error));
        const auto round = audit("cylinder",cylinder.get());
        check(round.size() == 3 && role(round,{1,1,0},z) == 1 && role(round,{1,1,10},Z) == 2 && role(round,{5*k,0,5},X) == 3,"cylinder roles");
        // A seam has the same face twice, and a closed edge the same vertex twice.
        int seams = 0;
        for (const auto &edge : edges(cylinder.get(),3)) {
            if (edge.sides.faces[0] == edge.sides.faces[1]) ++seams;
            else check(edge.sides.vertices[0] && edge.sides.vertices[0] == edge.sides.vertices[1],"closed edge");
        }
        check(seams == 1,"cylinder seam");

        const FXPoint profile[] = {{0,0},{60*k,0},{60*k,10},{20,10},{20,40*k},{0,40*k}};
        const FXBore bores[] = {{5,5,2*k > 4 ? 4 : 2*k},{40,5,1}};
        auto part = own(fx_extrude_polygon(0,profile,6,bores,2,7*k,&error));
        const auto sides = audit("polygon",part.get());
        check(sides.size() == 10 && role(sides,{1,20,0},z) == 1 && role(sides,{1,20,7*k},Z) == 2,"polygon caps");
        const Vec normals[] = {y,X,Y,X,Y,x};
        for (uint32_t i=0; i<6; ++i) {
            const auto &a = profile[i], &b = profile[(i+1)%6];
            check(role(sides,{(a.u+b.u)/2,(a.v+b.v)/2,3},normals[i]) == 100+i,"polygon side roles");
        }
        check(role(sides,{5+bores[0].radius,5,3},x) == 100000 && role(sides,{41,5,3},x) == 100001,"opening roles");
        for (int plane : {1,2}) check(audit("other planes",own(fx_extrude_polygon(plane,profile,6,bores,2,7*k,&error)).get()).size() == 10,"polygon in every plane");

        const auto circle = audit("circle",own(fx_extrude(0,1,0,0,5*k,0,9*k,&error)).get());
        check(circle.size() == 3 && role(circle,{5*k,0,4},X) == 100,"circle roles");
        const auto rectangle = audit("rectangle",own(fx_extrude(0,0,0,0,6*k,4,9*k,&error)).get());
        check(role(rectangle,{3,0,4},y) == 100 && role(rectangle,{0,2,4},x) == 103,"rectangle roles");
        audit("ellipse",own(fx_ellipse(1,0,0,5,10*k,3,&error)).get());

        const FXPoint ring[] = {{5,0},{5+9*k,0},{5+9*k,8},{5,8}};
        const FXBore core{9,4,1};
        check(audit("revolve",own(fx_revolve(0,ring,4,&core,1,90*k,&error)).get()).size() == 7,"partial revolution");
        const auto full = audit("full revolve",own(fx_revolve(0,ring,4,&core,1,360,&error)).get());
        check(full.size() == 5 && role(full,{5+9*k,4,0},X) == 101 && role(full,{5,4,0},x) == 103 && !count(full,{FX_NEW,0,1}),"revolution roles");
        const FXPoint half[] = {{0,0},{9,0},{0,8*k}};
        auto cone = own(fx_revolve(0,half,3,nullptr,0,360,&error));
        check(audit("cone",cone.get()).size() == 2,"side on the axis makes no face");
        // Seam, rim and tip. The tip belongs to a single face, given twice.
        const auto lines = edges(cone.get(),2);
        check(lines.size() == 3 && std::count_if(lines.begin(),lines.end(),[](const Edge &e) { return e.sides.faces[0] == e.sides.faces[1]; }) == 2,"cone tip");

        const FXPoint square[] = {{0,0},{10*k,0},{10*k,10},{0,10}}, six[] = {{2,0},{8,0},{10,5},{8,10},{2,10},{0,5}};
        const auto loft = audit("loft",own(fx_loft(0,square,4,square,4,10*k,&error)).get());
        check(role(loft,{3,0,3},y) == 100 && role(loft,{10*k,3,3},X) == 100+129 && role(loft,{0,3,3},x) == 100+3*129,"loft roles");
        audit("uneven loft",own(fx_loft(0,square,4,six,6,10,&error)).get());

        const FXPoint path[] = {{0,0},{20*k,0},{20*k,20,1-std::numbers::sqrt2},{20*k+10,30},{60*k,30}}; // Tangent quarter turn
        const auto pipe = audit("sweep",own(fx_sweep(0,path,5,k,&error)).get());
        check(pipe.size() == 6 && role(pipe,{0,0.3,0.3},x) == 1 && role(pipe,{60*k,30.3,0.3},X) == 2 && role(pipe,{10*k,0,k},Z) == 100 &&
              role(pipe,{20*k,10,k},Z) == 101 && role(pipe,{40*k,30,k},Z) == 103,"sweep roles");
    }
}

// Side + i is the side that begins at point i of the input, and Hole + j is opening j, whatever the direction, plane or shape.
void inputIndices() {
    const double quarter = std::numbers::sqrt2-1;
    const auto reversed = [](const std::vector<FXPoint> &p, bool closed) {
        std::vector<FXPoint> r(p.rbegin(),p.rend());
        for (size_t i=0; i<r.size(); ++i) r[i].bulge = i+1 == r.size() && !closed ? 0 : -p[(2*p.size()-2-i)%p.size()].bulge;
        return r;
    };
    const auto middle = [](const std::vector<FXPoint> &all, size_t i) {
        const auto &p = all[i], &q = all[(i+1)%all.size()];
        return FXPoint{(p.u+q.u+(q.v-p.v)*p.bulge)/2,(p.v+q.v-(q.u-p.u)*p.bulge)/2,0};
    };
    const auto at = [](int plane, double u, double v, double d) { return plane == 0 ? Vec{u,v,d} : plane == 1 ? Vec{u,d,v} : Vec{d,u,v}; };
    // A bevelled corner, a rounded corner and a bulged side.
    const std::vector<FXPoint> outline{{10,0,0},{50,0,0},{60,10,0},{60,30,quarter},{50,40,0},{10,40,0.2}};
    const std::vector<FXPoint> route{{0,0,0},{40,0,0},{40,20,-quarter},{50,30,0},{80,30,0}};
    const FXBore bores[] = {{20,10,3},{45,25,5}};
    const double s = std::numbers::sqrt2/2;
    for (bool clockwise : {false,true}) for (int plane : {0,1,2}) {
        const auto p = clockwise ? reversed(outline,true) : outline;
        const size_t n = p.size();
        const auto turn = [&](double u, double v) { return plane == 0 ? Vec{u*s,v,-u*s} : plane == 1 ? Vec{u*s,u*s,v} : Vec{-u*s,u*s,v}; };
        const auto extruded = audit("indices of an extrusion",own(fx_extrude_polygon(plane,p.data(),n,bores,2,8,&error)).get());
        const auto revolved = audit("indices of a revolution",own(fx_revolve(plane,p.data(),n,bores,2,90,&error)).get());
        auto box = own(fx_box(100,100,100,&error));
        const uint32_t face = plane == 0 ? 2 : plane == 1 ? 6 : 4;
        FXFrame frame{};
        const auto numbers = faces(box.get());
        const auto side = uint32_t(std::find_if(numbers.begin(),numbers.end(),[&](const Face &f) { return f.has({FX_NEW,0,face}); })-numbers.begin()+1);
        check(fx_frame(box.get(),side,&frame,&error),"relief frame");
        auto centred = p;
        for (auto &q : centred) { q.u -= 35; q.v -= 20; }
        const FXBore inner[] = {{-15,-10,3},{10,5,5}};
        std::vector<Face> reliefs[2];
        for (int cut : {0,1}) reliefs[cut] = audit("indices of a relief",own(fx_relief(box.get(),side,centred.data(),n,inner,2,8,cut,&error)).get(),{numbers});
        const auto onRelief = [&](double u, double v, double d) {
            const Vec o{frame.origin.x,frame.origin.y,frame.origin.z}, a{frame.u.x,frame.u.y,frame.u.z}, b{frame.v.x,frame.v.y,frame.v.z}, c = cross(a,b);
            Vec q;
            for (int i=0; i<3; ++i) q[i] = o[i]+a[i]*u+b[i]*v+c[i]*d;
            return q;
        };
        const auto everywhere = [&](double u, double v, uint32_t expected) {
            check(role(extruded,at(plane,u,v,4),{}) == expected,"index in an extrusion");
            check(role(revolved,turn(u,v),{}) == expected,"index in a revolution");
            for (int cut : {0,1}) check(role(reliefs[cut],onRelief(u-35,v-20,cut ? -4 : 4),{}) == expected,"index in a relief");
        };
        for (uint32_t i=0; i<n; ++i) everywhere(middle(p,i).u,middle(p,i).v,100+i);
        for (uint32_t j : {0,1}) everywhere(bores[j].u+bores[j].radius,bores[j].v,100000+j);

        // Profiles that start at different points, so both indices of a transition are checked.
        for (size_t shift : {size_t(0),size_t(2)}) for (bool opposite : {false,true}) {
            auto q = opposite ? reversed(p,true) : p;
            std::rotate(q.begin(),q.begin()+shift,q.end());
            const auto loft = audit("indices of a transition",own(fx_loft(plane,p.data(),n,q.data(),n,8,&error)).get());
            for (uint32_t i=0; i<n; ++i) {
                const auto m = middle(p,i);
                uint32_t j = 0;
                while (j < n && std::hypot(middle(q,j).u-m.u,middle(q,j).v-m.v) > 1e-6) ++j;
                check(role(loft,at(plane,m.u,m.v,4),{}) == 100+128*i+j,"index in a transition");
            }
        }
        const auto path = clockwise ? reversed(route,false) : route;
        const auto pipe = audit("indices of a sweep",own(fx_sweep(plane,path.data(),path.size(),2,&error)).get());
        for (uint32_t i=0; i+1<path.size(); ++i) check(role(pipe,at(plane,middle(path,i).u,middle(path,i).v,2),{}) == 100+i,"index in a sweep");
    }
}

void mechanical() {
    // 18 teeth have root lines and 60 do not. The first tip and the root after it keep their roles.
    for (int teeth : {18,60}) {
        const auto gear = audit("gear",own(fx_gear(teeth,1,6,5,&error)).get());
        const double a = std::numbers::pi/teeth, root = teeth/2.0-1.25;
        check(gear.size() == size_t(teeth)*(teeth == 18 ? 6 : 4)+3 && role(gear,{teeth/2.0+1,0,3},X) == 102 &&
              role(gear,{root*std::cos(a),root*std::sin(a),3},{std::cos(a),std::sin(a),0}) == 105 && role(gear,{2.5,0,3},x) == 100000,"gear roles");
    }
    for (double height : {10,14}) {
        const auto thread = audit("thread",own(fx_thread(6,1,height,&error)).get(),{},false);
        for (const auto &face : thread) check(face.rows.size() == 1,"thread rows");
        check(count(thread,{FX_NEW,0,1}) == 1 && count(thread,{FX_NEW,0,2}) == 1 && count(thread,{FX_NEW,0,100+4*3+3}) == 1,"thread roles");
    }
    const auto bearing = audit("bearing",own(fx_bearing(8,22,7,4,7,&error)).get(),{},false);
    for (uint32_t shift : {0,10}) for (uint32_t i : {1,2,3,6,7}) check(count(bearing,{FX_NEW,0,shift+i}) >= 1,"race roles");
    // Poles of the balls.
    edges(own(fx_bearing(8,22,7,4,7,&error)).get(),bearing.size());
    for (uint32_t i=0; i<7; ++i) check(count(bearing,{FX_NEW,0,100+i}) == 1,"ball roles");
}

void booleans(const FXShape *box) {
    const auto base = faces(box);
    const uint32_t bottom = flat(base,{0,0,0},z), top = flat(base,{0,0,10},Z), left = flat(base,{0,0,0},x), right = flat(base,{60,0,0},X),
                   front = flat(base,{0,0,0},y), back = flat(base,{0,40,0},Y);
    auto shifted = own(fx_transform(box,30,0,0,0,0,&error));
    const auto tool = faces(shifted.get());

    // Coplanar faces merge, one row per origin.
    const auto joined = audit("union",own(fx_fuse(box,shifted.get(),&error)).get(),{base,tool});
    check(joined.size() == 6,"merged union");
    for (auto [p,n,i] : {std::tuple{Vec{0,0,0},z,bottom},{Vec{0,0,10},Z,top},{Vec{0,0,0},y,front},{Vec{0,40,0},Y,back}})
        check(joined[flat(joined,p,n)-1].rows == std::vector<Row>{{FX_KEPT,1,i},{FX_KEPT,2,i}},"merged face has a row for each origin");
    check(!count(joined,{FX_KEPT,1,right}) && !count(joined,{FX_KEPT,2,left}),"faces inside the union");
    // The same body twice.
    const auto twice = audit("union with itself",own(fx_fuse(box,box,&error)).get(),{base,base});
    check(twice.size() == 6 && count(twice,{FX_KEPT,1,top}) == 1 && count(twice,{FX_KEPT,2,top}) == 1,"union with itself");
    const auto common = audit("intersection",own(fx_common(box,shifted.get(),&error)).get(),{base,tool});
    check(common.size() == 6 && count(common,{FX_KEPT,1,right}) == 1 && count(common,{FX_KEPT,2,left}) == 1 && !count(common,{FX_KEPT,1,left}),"intersection rows");

    // A slot along Y splits the top face, and cutting the right end removes a face.
    auto bar = own(fx_box(10,60,10,&error));
    auto slot = own(fx_transform(bar.get(),20,-10,6,0,0,&error));
    const auto split = audit("split",own(fx_cut(box,slot.get(),&error)).get(),{base,faces(slot.get())});
    check(count(split,{FX_KEPT,1,top}) == 2 && count(split,{FX_KEPT,1,bottom}) == 1 && split.size() == 10,"split face keeps its origin in both halves");
    auto end = own(fx_transform(bar.get(),55,-10,0,0,0,&error));
    const auto shorter = audit("removed",own(fx_cut(box,end.get(),&error)).get(),{base,faces(end.get())});
    check(shorter.size() == 6 && !count(shorter,{FX_KEPT,1,right}) && count(shorter,{FX_KEPT,1,left}) == 1,"removed face has no rows");

    // The failure that opens phase 27: the edge changes number, its two faces do not.
    auto pocket = own(fx_box(20,10,20,&error));
    uint32_t numbers[2];
    const std::set<Row> corner{{FX_KEPT,1,right},{FX_KEPT,1,back}};
    for (int i : {0,1}) {
        auto moved = own(fx_transform(pocket.get(),20,i ? -5 : 15,5,0,0,&error));
        auto cut = own(fx_cut(box,moved.get(),&error));
        const auto all = audit("pocket",cut.get(),{base,faces(moved.get())});
        const auto lines = edges(cut.get(),all.size());
        numbers[i] = vertical(lines,60,40);
        check(neighbours(all,lines[numbers[i]-1]) == corner,"same pair of faces");
        if (i) check(neighbours(all,lines[14]) != corner,"edge 15 is another one");
    }
    check(numbers[0] == 15 && numbers[1] == 18,"edge renumbered");

    // Tools of holes and countersinks. A hole across a slot leaves two pieces of the same wall.
    for (double d : {4.0,8.0}) for (int axis : {0,1,2}) {
        const auto hole = audit("hole",own(fx_hole(box,axis == 2 ? 20 : 30,axis ? 5 : 20,d,axis,&error)).get(),{base});
        check(hole.size() == 7 && count(hole,{FX_NEW,0,3}) == 1,"hole role");
        const auto sink = audit("countersink",own(fx_countersink(box,axis == 2 ? 20 : 30,axis ? 5 : 20,d,d+1.5,axis,&error)).get(),{base});
        check(sink.size() == 8 && count(sink,{FX_NEW,0,3}) == 1 && count(sink,{FX_NEW,0,6}) == 1,"countersink roles");
    }
}

void reliefs(const FXShape *box) {
    const auto base = faces(box);
    const uint32_t top = flat(base,{0,0,10},Z), right = flat(base,{60,0,0},X);
    const FXPoint square[] = {{-10,-10},{10,-10},{10,10},{-10,10}};
    const FXBore bore{0,0,3};
    for (double depth : {2.0,4.0}) for (int subtract : {0,1}) {
        const auto all = audit("relief",own(fx_relief(box,top,square,4,&bore,1,depth,subtract,&error)).get(),{base});
        check(all.size() == 13 && count(all,{FX_NEW,0,2}) == 1 && !count(all,{FX_NEW,0,1}) && count(all,{FX_NEW,0,100000}) == 1 &&
              count(all,{FX_KEPT,1,top}) == 2,"relief roles");
        for (uint32_t i=0; i<4; ++i) check(count(all,{FX_NEW,0,100+i}) == 1,"relief sides");
    }
    for (double distance : {3.0,-3.0}) {
        const auto all = audit("press",own(fx_press(box,top,distance,&error)).get(),{base});
        check(all.size() == 6 && all[flat(all,{0,0,10+distance},Z)-1].rows == std::vector<Row>{{FX_NEW,0,2}} && count(all,{FX_KEPT,1,right}) == 1,"pressed cap");
    }
    // Pressing beside a rounding leaves walls of their own.
    auto soft = own(fx_edges(box,0,0,0,2,&error));
    const auto rounded = faces(soft.get());
    const uint32_t lid = flat(rounded,{0,0,10},Z);
    const auto all = audit("press between roundings",own(fx_press(soft.get(),lid,3,&error)).get(),{rounded});
    size_t walls = 0;
    for (const auto &face : all) if (face.has({FX_GENERATED,1,lid})) { ++walls; check(face.rows.size() == 2,"wall between two faces"); }
    check(walls == 4 && all.size() == 30,"pressed walls");
}

void dressing(const FXShape *box) {
    const auto base = faces(box);
    const uint32_t right = flat(base,{60,0,0},X), back = flat(base,{0,40,0},Y), top = flat(base,{0,0,10},Z);
    const auto edge = vertical(edges(box,6),60,40);
    for (int chamfer : {0,1}) {
        for (double size : {1.0,2.0}) {
            const auto one = audit("one edge",own(fx_edges(box,0,edge,chamfer,size,&error)).get(),{base});
            Row a{FX_GENERATED,1,right}, b{FX_GENERATED,1,back};
            if (b < a) std::swap(a,b);
            check(one.size() == 7 && std::count_if(one.begin(),one.end(),[&](const Face &f) { return f.rows == std::vector<Row>{a,b}; }) == 1,"dressed edge");
        }
        check(audit("rim",own(fx_edges(box,top,0,chamfer,1,&error)).get(),{base}).size() == 10,"rim");
        const auto all = audit("every edge",own(fx_edges(box,0,0,chamfer,1,&error)).get(),{base});
        size_t kinds[4]{};
        std::set<std::vector<Row>> distinct;
        for (const auto &face : all) {
            ++kinds[face.rows.size()];
            distinct.insert(face.rows);
            check(face.rows.size() <= 3 && (face.rows[0][0] == FX_KEPT) == (face.rows.size() == 1),"dressed rows");
        }
        check(all.size() == 26 && kinds[1] == 6 && kinds[2] == 12 && kinds[3] == 8 && distinct.size() == 26,"faces, edges and corners");
    }
}

void shells(const FXShape *box) {
    // A union that Open CASCADE cannot offset used to end the process.
    auto post = own(fx_box(20,50,20,&error)), moved = own(fx_transform(post.get(),20,5,5,0,0,&error)), joined = own(fx_fuse(box,moved.get(),&error));
    for (uint32_t opening=1; opening<=faces(joined.get()).size(); ++opening) if (!own(fx_shell(joined.get(),opening,1,&error))) check(error.message[0],"shell of a union");
    // Sharp, chamfered and rounded bodies go through each of the three methods.
    for (int kind : {0,1,2}) {
        auto body = own(kind ? fx_edges(box,0,0,kind == 1,2,&error) : fx_transform(box,0,0,0,0,0,&error));
        const auto base = faces(body.get());
        for (uint32_t opening=1; opening<=base.size(); ++opening) {
            FXFrame frame{};
            if (!fx_frame(body.get(),opening,&frame,&error)) continue;
            auto hollow = own(fx_shell(body.get(),opening,1,&error));
            const auto all = audit("shell",hollow.get(),{base});
            // The rim is what is left of the opening. Beside a rounding there is nothing left.
            for (uint32_t i=1; i<=base.size(); ++i) check(count(all,{FX_KEPT,1,i}) == (kind == 2 && i == opening ? 0 : 1),"outside of a shell");
            std::set<std::vector<Row>> inside;
            for (const auto &face : all) {
                if (face.rows[0][0] == FX_KEPT) continue;
                check(inside.insert(face.rows).second,"inner walls can be told apart");
                for (auto [k,input,source] : face.rows) {
                    check(k == FX_GENERATED,"inner wall kind");
                    const auto &from = base[source-1];
                    if (face.rows.size() > 1 || !from.flat) continue;
                    check(face.flat && std::abs(dot(face.triangles[0].p[0]-from.triangles[0].p[0],from.triangles[0].n)+1) < 1e-3,"inner wall is parallel to its source");
                }
            }
            check(inside.size() >= 5,"inner walls");
        }
    }
    // Concave bodies.
    const FXPoint profile[] = {{0,0},{60,0},{60,20},{20,20},{20,40},{0,40}};
    auto bracket = own(fx_extrude_polygon(0,profile,6,nullptr,0,20,&error));
    const auto base = faces(bracket.get());
    audit("concave shell",own(fx_shell(bracket.get(),flat(base,{0,0,20},Z),2,&error)).get(),{base});
    for (auto [p,n] : {std::pair{Vec{40,20,0},Y},{Vec{20,30,0},X}}) {
        const auto side = flat(base,p,n);
        check(count(audit("shell beside a concave edge",own(fx_shell(bracket.get(),side,2,&error)).get(),{base}),{FX_GENERATED,1,side}) == 4,"end of the shaft");
    }
}

void copies(const FXShape *box) {
    auto plate = own(fx_hole(box,20,10,8,0,&error));
    const size_t total = faces(plate.get()).size();
    auto turned = own(fx_transform(plate.get(),3,-4,5,2,90,&error));
    const Place turn = [](Vec p) { return Vec{30-(p[1]-20)+3,20+(p[0]-30)-4,p[2]+5}; };
    auto mirrored = own(fx_mirror(plate.get(),2,-5,&error));
    const Place flip = [](Vec p) { return Vec{-10-p[0],p[1],p[2]}; };
    for (auto &[copy,base] : {std::pair{turned.get(),faces(plate.get(),turn)}, {mirrored.get(),faces(plate.get(),flip,true)}}) {
        const auto all = audit("copy",copy,{base});
        check(all.size() == total,"copied faces");
        for (uint32_t i=1; i<=total; ++i) check(count(all,{FX_KEPT,1,i}) == 1,"copy keeps every face");
    }
    auto bearing = own(fx_bearing(8,22,7,4,7,&error));
    const size_t parts = faces(bearing.get()).size();
    const auto moved = audit("moved assembly",own(fx_transform(bearing.get(),0,0,0,0,0,&error)).get(),{faces(bearing.get())});
    for (uint32_t i=1; i<=parts; ++i) check(count(moved,{FX_KEPT,1,i}) == 1,"assembly keeps every face");

    auto path = (std::filesystem::temp_directory_path() / "otriform-origins-XXXXXX").string();
    check(mkdtemp(path.data()),"origins: temporary directory");
    for (int brep : {0,1}) {
        const auto file = path + (brep ? "/plate.brep" : "/plate.step");
        check(fx_export(turned.get(),file.c_str(),brep ? 2 : 0,0.05,&error),"origins: export");
        auto read = own(fx_import(file.c_str(),brep,&error));
        const auto all = audit("import",read.get());
        for (uint32_t i=0; i<all.size(); ++i) check(all[i].rows == std::vector<Row>{{FX_NEW,0,i+1}},"imported faces by number");
        // Imported faces may carry a location of their own.
        const auto cut = audit("cut of an import",own(fx_hole(read.get(),20,20,3,0,&error)).get(),{all});
        check(cut.size() == all.size()+1 && count(cut,{FX_NEW,0,3}) == 1,"hole in an import");
    }
    std::filesystem::remove_all(path);
}

// Everything a document may read about the numbers of a body: origins, then edges with their vertices, in order.
uint64_t numbering(const FXShape *shape) {
    const FXOrigin *rows = nullptr;
    const FXEdgeTopology *lines = nullptr;
    size_t faceRows = 0, lineCount = 0;
    check(shape && fx_origins(shape,&rows,&faceRows,&error) && fx_edge_topology(shape,&lines,&lineCount,&error),"numbering");
    uint64_t hash = 14695981039346656037u;
    const auto add = [&](uint32_t value) { hash = (hash^value)*1099511628211u; };
    for (size_t i=0; i<faceRows; ++i) for (auto v : {rows[i].face,rows[i].input,rows[i].source,rows[i].kind}) add(v);
    for (size_t i=0; i<lineCount; ++i) for (auto v : {lines[i].faces[0],lines[i].faces[1],lines[i].vertices[0],lines[i].vertices[1]}) add(v);
    return hash;
}

// Documents up to version 7 hold these numbers. Each run of the tests is another process, with other memory addresses.
void numbers(const FXShape *box) {
    const FXPoint profile[] = {{0,0},{60,0},{60,20},{20,20},{20,40},{0,40}};
    auto cylinder = own(fx_cylinder(10,20,&error)), bracket = own(fx_extrude_polygon(1,profile,6,nullptr,0,15,&error));
    auto cone = own(fx_edges(cylinder.get(),0,0,1,0.5,&error)), sunk = own(fx_countersink(box,20,20,6,9,0,&error));
    auto bevelled = own(fx_edges(box,0,0,1,2,&error)), rounded = own(fx_edges(box,0,0,0,2,&error));
    auto bar = own(fx_transform(box,20,-15,5,0,0,&error));
    struct Case { const char *what; std::function<FXShape *()> make; uint64_t expected; };
    const Case cases[] = {
        // These never changed between runs, and the correction of the shells must not touch them.
        {"box",[&] { return fx_shell(box,6,1,&error); },8196429958611462523u},
        {"cylinder",[&] { return fx_shell(cylinder.get(),2,1,&error); },4159279614294299972u},
        {"bracket through a cap",[&] { return fx_shell(bracket.get(),7,1,&error); },6114130902874813412u},
        {"bracket beside its concave edge",[&] { return fx_shell(bracket.get(),3,1,&error); },13793225031188461146u},
        {"bevelled box",[&] { return fx_shell(bevelled.get(),1,1,&error); },4903078051393947426u},
        {"rounded box",[&] { return fx_shell(rounded.get(),1,1,&error); },17192987121245261051u},
        {"cut",[&] { return fx_cut(box,bar.get(),&error); },12810142185775433068u},
        {"union",[&] { return fx_fuse(box,bar.get(),&error); },1071542302130837401u},
        {"every rounding",[&] { return fx_edges(sunk.get(),0,0,0,0.5,&error); },1955602759618059382u},
        // These followed the memory addresses.
        {"bevelled cylinder",[&] { return fx_shell(cone.get(),4,0.4,&error); },336084854518334960u},
        {"bracket through a side",[&] { return fx_shell(bracket.get(),1,0.4,&error); },2459505165289153027u},
        {"countersunk box",[&] { return fx_shell(sunk.get(),1,0.4,&error); },17751884557105585728u},
    };
    std::vector<Shape> kept; // Alive, so that every repetition gets other addresses.
    for (const auto &c : cases) for (int i=0; i<6; ++i) {
        kept.push_back(own(c.make()));
        const auto hash = numbering(kept.back().get());
        if (hash != c.expected) std::cerr << c.what << ' ' << hash << "u: ";
        check(hash == c.expected,"numbers changed");
    }
}

// Names cannot tell apart the two rims of a drill, so a document relies on this: while the numbering stays the same, so does the side.
void twins() {
    const FXPoint square[] = {{0,-30},{30,-30},{30,30},{0,30}};
    auto cylinder = own(fx_cylinder(10,20,&error)), block = own(fx_extrude_polygon(0,square,4,nullptr,0,20,&error));
    auto half = own(fx_cut(cylinder.get(),block.get(),&error));
    size_t compared = 0;
    const auto follow = [&](std::map<uint64_t,std::vector<int>> &known, const FXShape *body, int axis, double offset, double size) {
        auto drilled = own(fx_hole(body,offset,10,size,axis,&error));
        const auto all = edges(drilled.get(),faces(drilled.get()).size());
        std::vector<int> sides;
        for (const auto &edge : all) sides.push_back(edge.a[2-axis] < 0 ? -1 : 1);
        std::vector<int> twins;
        for (size_t i=0; i<all.size(); ++i) {
            const auto pair = std::minmax(all[i].sides.faces[0],all[i].sides.faces[1]);
            const auto same = std::count_if(all.begin(),all.end(),[&](const Edge &e) { return std::minmax(e.sides.faces[0],e.sides.faces[1]) == pair; });
            twins.push_back(same > 1 && pair.first != pair.second ? sides[i] : 0);
        }
        const auto [entry,first] = known.insert({numbering(drilled.get()),twins});
        compared += !first;
        check(entry->second == twins,"twin edges swapped with the same numbering");
    };
    for (auto *body : {cylinder.get(),half.get()}) for (int axis : {1,2}) {
        if (body == half.get() && axis == 2) continue; // Its rims lie on different faces.
        std::map<uint64_t,std::vector<int>> known;
        const double shift = body == half.get() ? -4 : 0;
        for (double offset : {-3.0,-2.0,-0.5,0.0,0.5,2.0,3.0}) for (double size : {1.0,2.0,3.5}) follow(known,body,axis,offset+shift,size);
        for (double angle : {0.0,40.0,90.0,140.0,180.0,220.0,270.0,320.0}) {
            if (body == half.get()) break;
            auto turned = own(fx_transform(body,0,0,0,2,angle,&error));
            follow(known,turned.get(),axis,0,3);
        }
    }
    check(compared > 40,"twins compared");
}

// The steps of a history share their input: no operation may leave a trace in it, not even in its tolerances, also when it fails.
void reuse() {
    auto path = (std::filesystem::temp_directory_path() / "otriform-reuse-XXXXXX").string();
    check(mkdtemp(path.data()),"reuse: temporary directory");
    const auto text = [&](const FXShape *shape) {
        const auto file = path + "/body.brep";
        check(fx_export(shape,file.c_str(),2,0.05,&error),"reuse: export");
        std::ifstream in(file);
        return std::string(std::istreambuf_iterator<char>(in),{});
    };
    const FXPoint square[] = {{-3,-3},{3,-3},{3,3},{-3,3}};
    const FXPoint wide[] = {{-20,-15},{20,-15},{20,15},{-20,15}}, narrow[] = {{-8,-9},{9,-7},{8,8},{-9,7}};
    auto cylinder = own(fx_cylinder(20,30,&error)), box = own(fx_box(80,60,12,&error));
    auto rounded = own(fx_edges(box.get(),2,0,0,2,&error));
    const std::pair<const char *,Shape> bodies[] = {
        {"box",own(fx_box(80,60,12,&error))},
        {"plate",own(fx_hole(rounded.get(),20,20,6,0,&error))},
        {"drilled cylinder",own(fx_hole(cylinder.get(),0,15,8,1,&error))},
        {"transition",own(fx_loft(0,wide,4,narrow,4,40,&error))},
    };
    auto bar = own(fx_box(10,10,60,&error));
    size_t made = 0, failed = 0;
    for (const auto &[what,body] : bodies) {
        const auto *base = body.get();
        FXMeasure m{};
        check(fx_measure(base,&m,&error),"reuse: measure");
        const double x = (m.min[0]+m.max[0])/2, y = (m.min[1]+m.max[1])/2, z = m.min[2]-5;
        auto through = own(fx_transform(bar.get(),x,y,z,0,0,&error)), grazing = own(fx_transform(bar.get(),m.max[0]-10+5e-8,y,z,0,0,&error));
        auto beside = own(fx_transform(base,3,0,0,0,0,&error));
        const auto query = [](int done) { check(done,error.message); return static_cast<FXShape *>(nullptr); };
        const std::function<FXShape *()> operations[] = {
            [&] { return fx_hole(base,x+9,y+3,5,0,&error); },
            [&] { return fx_countersink(base,x+9,y+3,3,5,0,&error); },
            [&] { return fx_edges(base,0,0,0,0.3,&error); },
            [&] { return fx_edges(base,0,0,1,0.3,&error); },
            [&] { return fx_shell(base,2,1,&error); },
            [&] { return fx_press(base,2,3,&error); },
            [&] { return fx_press(base,2,-3,&error); },
            [&] { return fx_relief(base,2,square,4,nullptr,0,2,0,&error); },
            [&] { return fx_relief(base,2,square,4,nullptr,0,2,1,&error); },
            [&] { return fx_transform(base,1,2,3,2,20,&error); },
            [&] { return fx_mirror(base,2,-50,&error); },
            [&] { return fx_fuse(base,through.get(),&error); },
            [&] { return fx_cut(base,through.get(),&error); },
            [&] { return fx_common(base,through.get(),&error); },
            [&] { return fx_cut(base,grazing.get(),&error); },
            [&] { return fx_common(base,beside.get(),&error); },
            [&] { double volume; return query(fx_overlap(base,grazing.get(),&volume,&error)); },
            [&] { FXDrawing out{}; query(fx_drawing(base,3,y+0.3,&out,&error)); fx_free_drawing(&out); return static_cast<FXShape *>(nullptr); },
            [&] { FXMesh mesh{}; query(fx_mesh(base,0.05,&mesh,&error)); fx_free_mesh(mesh); return static_cast<FXShape *>(nullptr); },
            [&] { return query(fx_export(base,(path+"/body.stl").c_str(),1,0.05,&error)); },
            [&] { return query(fx_export(base,(path+"/body.step").c_str(),0,0.05,&error)); },
            // Rejected after the geometry was tried.
            [&] { return fx_edges(base,0,0,0,25,&error); },
            [&] { return fx_shell(base,2,11.9,&error); },
            [&] { return fx_hole(base,m.max[0]+20,y,5,0,&error); },
            [&] { return fx_common(base,bar.get(),&error); },
        };
        const std::string clean[] = {text(base),text(through.get()),text(grazing.get()),text(beside.get()),text(bar.get())};
        std::vector<std::string> first;
        for (int round=0; round<3; ++round) for (size_t i=0; i<std::size(operations); ++i) {
            auto result = own(operations[i]());
            const auto now = result ? std::to_string(numbering(result.get())) + text(result.get()) : std::string();
            ++(result ? made : failed);
            if (first.size() == i) first.push_back(now);
            const bool same = now == first[i];
            size_t input = 0;
            for (auto *shape : {base,static_cast<const FXShape *>(through.get()),static_cast<const FXShape *>(grazing.get()),
                                static_cast<const FXShape *>(beside.get()),static_cast<const FXShape *>(bar.get())}) {
                if (text(shape) != clean[input]) std::cerr << what << ", operation " << i << ", input " << input << ": ";
                check(text(shape) == clean[input],"an operation changed its input");
                ++input;
            }
            if (!same) std::cerr << what << ", operation " << i << ", round " << round << ": ";
            check(same,"a reused body gave another result");
        }
    }
    check(made > 150 && failed > 60,"reuse: operations tried");
    std::filesystem::remove_all(path);
}

void invalid(const FXShape *box) {
    const FXOrigin *rows = nullptr;
    const FXEdgeTopology *table = nullptr;
    size_t n = 0;
    check(!fx_origins(nullptr,&rows,&n,&error) && error.message[0],"origins without shape");
    check(!fx_origins(box,nullptr,&n,&error) && error.message[0],"origins without rows");
    check(!fx_origins(box,&rows,nullptr,&error) && error.message[0],"origins without count");
    check(!fx_edge_topology(nullptr,&table,&n,&error) && error.message[0],"edges without shape");
    check(!fx_edge_topology(box,nullptr,&n,&error) && error.message[0],"edges without rows");
    check(!fx_edge_topology(box,&table,nullptr,&error) && error.message[0],"edges without count");
    for (auto *shape : {fx_fuse(nullptr,box,&error),fx_cut(box,nullptr,&error),fx_common(nullptr,nullptr,&error),fx_edges(nullptr,0,0,0,1,&error),
                        fx_shell(nullptr,1,1,&error),fx_press(nullptr,1,1,&error),fx_hole(nullptr,0,0,1,0,&error),fx_countersink(nullptr,0,0,1,2,0,&error),
                        fx_mirror(nullptr,0,0,&error),fx_transform(nullptr,0,0,0,0,0,&error),fx_relief(nullptr,1,nullptr,0,nullptr,0,1,0,&error)})
        check(!shape && error.message[0],"operation without body");
    // Both buffers live as long as the shape.
    const FXOrigin *again = nullptr;
    const FXEdgeTopology *same = nullptr;
    check(fx_origins(box,&rows,&n,&error) && n == 6 && fx_edge_topology(box,&table,&n,&error) && n == 12 &&
          fx_origins(box,&again,&n,&error) && fx_edge_topology(box,&same,&n,&error) && rows == again && table == same,"stable buffers");
    std::set<uint32_t> corners;
    for (int i=0; i<12; ++i) corners.insert(table[i].vertices,table[i].vertices+2);
    check(corners == std::set<uint32_t>{1,2,3,4,5,6,7,8},"box vertices");
}
}

// Several contours: areas, nesting, rejections and one role for every face.
void regions() {
    const auto volume = [](const Shape &shape) {
        FXMeasure m{};
        check(shape && fx_measure(shape.get(),&m,&error),"region: solid");
        return m.volume;
    };
    const auto near = [](double a, double b) { return std::abs(a-b) < 1e-6*std::max(1.0,std::abs(b)); };
    const FXPoint plate[] = {{0,0},{100,0},{100,60},{0,60}}, window[] = {{10,10},{50,10},{50,30},{10,30}},
        clockwise[] = {{10,10},{10,30},{50,30},{50,10}}, island[] = {{20,15},{30,15},{30,25},{20,25}},
        away[] = {{200,0},{220,0},{220,20},{200,20}};
    const FXBore bore{80,30,5};
    for (const auto *hole : {window,clockwise}) {
        const FXLoop loops[] = {{plate,4},{hole,4}};
        check(near(volume(own(fx_extrude_region(0,loops,1,nullptr,0,1,&error))),6000),"region: 6000 mm2");
        check(near(volume(own(fx_extrude_region(0,loops,2,nullptr,0,1,&error))),5200),"region: 5200 mm2");
        for (int plane : {0,1,2}) {
            const auto part = own(fx_extrude_region(plane,loops,2,&bore,1,10,&error));
            check(near(volume(part),52000-250*std::numbers::pi),"region: extruded volume");
            const auto all = audit("region",part.get());
            check(all.size() == 11 && count(all,{FX_NEW,0,100000}) == 1,"region: faces");
            for (uint32_t i=0; i<8; ++i) check(count(all,{FX_NEW,0,100+i}) == 1,"region: side roles");
        }
    }
    // Side roles follow the points, whichever way each contour turns.
    const FXLoop two[] = {{plate,4},{clockwise,4}};
    const auto sided = audit("region indices",own(fx_extrude_region(0,two,2,nullptr,0,10,&error)).get());
    check(role(sided,{50,0,5},y) == 100 && role(sided,{10,20,5},X) == 104 && role(sided,{30,30,5},y) == 105,"region: index of a side");

    const FXLoop all[] = {{plate,4},{window,4},{island,4},{away,4}};
    int parents[5];
    check(fx_regions(0,all,4,&bore,1,parents,&error),"region: classify");
    check(parents[0] == -1 && parents[1] == 0 && parents[2] == 1 && parents[3] == -1 && parents[4] == 0,"region: two roots and depth");

    // Concave contour, arcs, a circle as the boundary.
    const FXPoint notch[] = {{10,10},{40,10},{40,20,1},{30,20},{30,40},{10,40}};
    const FXLoop curved[] = {{plate,4},{notch,6}};
    audit("region with arcs",own(fx_extrude_region(0,curved,2,nullptr,0,3,&error)).get());
    const FXBore rings[] = {{0,0,10},{0,0,4}};
    const auto ring = own(fx_extrude_region(0,nullptr,0,rings,2,2,&error));
    check(near(volume(ring),168*std::numbers::pi),"region: circular boundary");
    const auto round = audit("circular region",ring.get());
    check(count(round,{FX_NEW,0,100000}) == 1 && count(round,{FX_NEW,0,100001}) == 1,"region: bore roles");

    for (double degrees : {90.0,360.0}) {
        const auto turned = own(fx_revolve_region(0,two,2,nullptr,0,degrees,&error));
        check(near(volume(turned),(6000*50-800*30)*degrees*std::numbers::pi/180),"region: revolved volume");
        audit("revolved region",turned.get());
    }
    const auto box = own(fx_box(120,80,20,&error));
    const auto top = flat(faces(box.get()),{0,0,20},Z);
    const FXPoint outer[] = {{-30,-20},{30,-20},{30,20},{-30,20}}, inner[] = {{-10,-10},{10,-10},{10,10},{-10,10}};
    const FXLoop frame[] = {{outer,4},{inner,4}};
    const double before = volume(own(fx_box(120,80,20,&error)));
    for (int cut : {0,1}) {
        const auto part = own(fx_relief_region(box.get(),top,frame,2,nullptr,0,4,cut,&error));
        check(near(volume(part),before+(cut ? -8000 : 8000)),"region: relief volume");
        const auto relief = audit("relief region",part.get(),{faces(box.get())});
        for (uint32_t i=0; i<8; ++i) check(count(relief,{FX_NEW,0,100+i}) == 1,"region: relief sides");
    }
    check(near(volume(own(fx_box(120,80,20,&error))),before) && near(volume(Shape(own(fx_fuse(box.get(),box.get(),&error)))),before),"region: base untouched");

    const auto rejected = [&](std::vector<FXLoop> loops, std::vector<FXBore> bores, const char *text) {
        const bool ok = fx_validate_region(0,loops.data(),loops.size(),bores.data(),bores.size(),&error);
        if (ok || std::string(error.message).find(text) == std::string::npos) std::cerr << "expected '" << text << "', got '" << error.message << "' ";
        check(!ok && std::string(error.message).find(text) != std::string::npos,"region: rejection");
    };
    const FXPoint bow[] = {{0,0},{10,10},{10,0},{0,10}}, pinched[] = {{0,0},{10,0},{10,10},{5,0},{0,10}},
        spike[] = {{0,0},{10,0},{5,0},{5,5}}, line[] = {{0,0},{5,0},{10,0}},
        crossing[] = {{90,10},{110,10},{110,20},{90,20}}, edge[] = {{0,10},{10,10},{10,20},{0,20}},
        beside[] = {{100,0},{120,0},{120,60},{100,60}};
    rejected({{bow,4}},{},"cruzarse");
    rejected({{pinched,5}},{},"contorno");
    rejected({{spike,4}},{},"contorno");
    rejected({{line,3}},{},"contorno");
    rejected({{plate,2}},{},"abierto");
    rejected({{plate,4},{crossing,4}},{},"se cruzan");
    rejected({{plate,4},{edge,4}},{},"se tocan");
    rejected({{plate,4},{beside,4}},{},"se tocan");
    rejected({{plate,4},{plate,4}},{},"coinciden");
    rejected({{plate,4}},{{80,5,5}},"se tocan");
    rejected({{plate,4},{away,4}},{},"fuera");
    rejected({{plate,4},{window,4},{island,4}},{},"otra región");
    rejected({{window,4},{plate,4}},{},"borde exterior");
    rejected({},{},"ningún contorno");
    check(!fx_regions(0,all,4,nullptr,0,nullptr,&error) && !fx_extrude_region(3,two,2,nullptr,0,1,&error),"region: bad arguments");
}

void checkOrigins() {
    auto box = own(fx_box(60,40,10,&error));
    invalid(box.get());
    primitives();
    inputIndices();
    mechanical();
    booleans(box.get());
    reliefs(box.get());
    regions();
    dressing(box.get());
    shells(box.get());
    copies(box.get());
    numbers(box.get());
    twins();
    reuse();
}
