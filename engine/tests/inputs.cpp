// No operation may change what it receives, whether it works or not: the application keeps those bodies between edits.
// By hand, after a change in the engine or in Open CASCADE. Every body is written down before and after each operation, with its tolerances, curves, surfaces and triangles.
#include "otriform.h"
#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <functional>
#include <iterator>
#include <map>
#include <memory>
#include <string>
#include <unistd.h>
#include <vector>

namespace {
using Own = std::unique_ptr<FXShape, void (*)(FXShape *)>;
Own own(FXShape *shape) { return {shape, fx_free_shape}; }
FXError error;
const std::string file = std::string(getenv("TMPDIR") ? getenv("TMPDIR") : "/tmp/") + "/otriform-inputs-" + std::to_string(getpid());

std::string written(const FXShape *shape) {
    if (!fx_export(shape, file.c_str(), 2, 0.05, &error)) { fprintf(stderr, "cannot write: %s\n", error.message); exit(1); }
    std::ifstream in(file, std::ios::binary);
    return {std::istreambuf_iterator<char>(in), {}};
}

struct Body { std::string name; Own shape; std::string text; };
struct Count { int good = 0, refused = 0, changed = 0; };
std::vector<Body> bodies;
std::map<std::string, Count> counts;

void add(const char *name, FXShape *made) {
    if (!made) { fprintf(stderr, "%s: %s\n", name, error.message); exit(1); }
    auto shape = own(made);
    auto text = written(shape.get());
    bodies.push_back({name, std::move(shape), std::move(text)});
}

/// `run` tells if it worked. Everything alive has to stay as it was: a copy shares its geometry with the first body.
void check(const char *operation, const std::string &what, std::vector<Body *> inputs, const std::function<bool()> &run) {
    const bool good = run();
    auto &count = counts[operation];
    ++(good ? count.good : count.refused);
    for (auto *body : inputs) {
        auto now = written(body->shape.get());
        if (now == body->text) continue;
        ++count.changed;
        fprintf(stderr, "%s %s%s changes «%s»\n", operation, what.c_str(), good ? "" : " (refused)", body->name.c_str());
        body->text = std::move(now);
    }
}

/// At most `most` numbers from 1 to `count`, spread out.
std::vector<uint32_t> some(size_t count, size_t most) {
    std::vector<uint32_t> result;
    for (size_t i = 0; i < std::min(count, most); ++i) result.push_back(uint32_t(i * count / std::min(count, most) + 1));
    return result;
}
}

int main() {
    const FXPoint wide[] = {{0,0,0},{14,0,0},{14,10,0},{0,10,0}}, narrow[] = {{0,0,0},{8,0,0},{8,6,0},{0,6,0}}, corner[] = {{1,1,0},{7,1,0},{4,6,0}};
    const FXPoint ell[] = {{0,0,0},{40,0,0},{40,10,0},{10,10,0},{10,40,0},{0,40,0}}, half[] = {{5,0,0},{15,0,0},{12,10,0.3},{5,12,0}};
    const FXPoint path[] = {{0,0,0},{30,0,0},{30,20,0}}, arcs[] = {{0,0,0.4},{30,0,0},{30,20,-0.3},{0,20,0}};
    add("box", fx_box(20,20,10,&error));
    add("cylinder", fx_cylinder(10,20,&error));
    add("plate", fx_hole(bodies[0].shape.get(),10,10,5,0,&error));
    add("loft", fx_loft(0,wide,4,narrow,4,70,&error));
    add("round loft", fx_edges(bodies[3].shape.get(),0,6,0,1.5,&error));
    add("arm", fx_edges(bodies[4].shape.get(),5,0,1,0.5,&error)); // Its chamfers add knots to the surface of the loft.
    add("turned arm", fx_transform(bodies[5].shape.get(),100,0,0,1,90,&error));
    add("mirrored arm", fx_mirror(bodies[6].shape.get(),2,-40,&error));
    add("loft to a triangle", fx_loft(0,wide,4,corner,3,30,&error));
    add("ellipse", fx_ellipse(0,0,0,20,10,10,&error));
    add("L", fx_extrude_polygon(0,ell,6,nullptr,0,20,&error));
    add("arcs", fx_extrude_polygon(0,arcs,4,nullptr,0,8,&error));
    add("revolution", fx_revolve(1,half,4,nullptr,0,360,&error));
    add("sweep", fx_sweep(1,path,3,3,&error));
    add("gear", fx_gear(18,1.5,8,6,&error));
    add("thread", fx_thread(8,1.25,10,&error));
    add("bearing", fx_bearing(8,22,7,4,7,&error));
    add("shell", fx_shell(bodies[2].shape.get(),2,1,&error));
    // What a file gives has other curves and tolerances.
    const std::string step = file + ".step";
    if (!fx_export(bodies[5].shape.get(),step.c_str(),0,0.05,&error)) return 1;
    add("imported arm", fx_import(step.c_str(),0,&error));
    remove(step.c_str());

    for (auto &body : bodies) {
        const auto *shape = body.shape.get();
        const FXEdgeTopology *rows; size_t edges = 0, faces = 0, count = 0;
        const FXOrigin *origins;
        check("topology","",{&body},[&]{ return fx_edge_topology(shape,&rows,&edges,&error) != 0; });
        check("origins","",{&body},[&]{ return fx_origins(shape,&origins,&count,&error) != 0; });
        for (size_t i = 0; i < count; ++i) faces = std::max<size_t>(faces,origins[i].face);
        FXMeasure size;
        check("measure","",{&body},[&]{ return fx_measure(shape,&size,&error) != 0; });
        for (double deflection : {0.05,0.5}) check("mesh",std::to_string(deflection),{&body},[&]{
            FXMesh mesh;
            const bool good = fx_mesh(shape,deflection,&mesh,&error) != 0;
            if (good) fx_free_mesh(mesh);
            return good;
        });
        for (int format : {0,1}) check(format ? "export STL" : "export STEP","",{&body},[&]{ return fx_export(shape,(file+".out").c_str(),format,0.1,&error) != 0; });
        for (int view : {0,1,2,3}) for (double y : {(size.min[1]+size.max[1])/2,size.max[1]+5}) check("drawing",std::to_string(view),{&body},[&]{
            FXDrawing drawing;
            const bool good = fx_drawing(shape,view,y,&drawing,&error) != 0;
            if (good) fx_free_drawing(&drawing);
            return good;
        });
        const auto made = [&](const char *name, const std::string &what, const std::function<FXShape *()> &run) { check(name,what,{&body},[&]{ return bool(own(run())); }); };
        for (auto edge : some(edges,40)) for (int chamfer : {0,1}) for (double length : {0.5,1.375,6.0})
            made(chamfer ? "chamfer" : "fillet","edge "+std::to_string(edge)+" size "+std::to_string(length),[&]{ return fx_edges(shape,0,edge,chamfer,length,&error); });
        const FXPoint square[] = {{-1,-1,0},{1,-1,0},{1,1,0},{-1,1,0}};
        for (auto face : some(faces,16)) {
            FXFrame frame;
            check("frame",std::to_string(face),{&body},[&]{ return fx_frame(shape,face,&frame,&error) != 0; });
            for (int chamfer : {0,1}) made(chamfer ? "chamfer" : "fillet","face "+std::to_string(face),[&]{ return fx_edges(shape,face,0,chamfer,0.5,&error); });
            for (double thickness : {0.5,2.0}) made("shell","face "+std::to_string(face),[&]{ return fx_shell(shape,face,thickness,&error); });
            for (double distance : {1.0,-1.0}) made("press","face "+std::to_string(face),[&]{ return fx_press(shape,face,distance,&error); });
            for (int subtract : {0,1}) made("relief","face "+std::to_string(face),[&]{ return fx_relief(shape,face,square,4,nullptr,0,1.5,subtract,&error); });
        }
        for (int axis : {0,1,2}) for (double away : {0.0,0.2,9.0}) {
            const int u = axis == 2 ? 1 : 0, v = axis == 0 ? 1 : 2;
            const double a = (size.min[u]+size.max[u])/2 + away*(size.max[u]-size.min[u]), b = (size.min[v]+size.max[v])/2;
            made("hole",std::to_string(axis),[&]{ return fx_hole(shape,a,b,3,axis,&error); });
            made("countersink",std::to_string(axis),[&]{ return fx_countersink(shape,a,b,3,5,axis,&error); });
        }
        made("transform","",[&]{ return fx_transform(shape,5,1,2,0,35,&error); });
        made("mirror","",[&]{ return fx_mirror(shape,1,-7,&error); });
        // With a part that crosses it, with its own copy, with one far away and with itself.
        auto box = own(fx_box(7,7,40,&error)), post = own(fx_transform(box.get(),(size.min[0]+size.max[0])/2-1,(size.min[1]+size.max[1])/2-2,size.min[2]-3,0,20,&error));
        auto twin = own(fx_transform(shape,2,1,1.5,0,10,&error)), far = own(fx_transform(shape,500,0,0,0,0,&error));
        std::vector<Body> tools;
        tools.push_back({"post",std::move(post),""}); tools.push_back({"copy of " + body.name,std::move(twin),""}); tools.push_back({"far copy of " + body.name,std::move(far),""});
        for (auto &tool : tools) {
            tool.text = written(tool.shape.get());
            const auto *other = tool.shape.get();
            for (bool turned : {false,true}) {
                const auto *a = turned ? other : shape, *b = turned ? shape : other;
                check("fuse",tool.name,{&body,&tool},[&]{ return bool(own(fx_fuse(a,b,&error))); });
                check("cut",tool.name,{&body,&tool},[&]{ return bool(own(fx_cut(a,b,&error))); });
                check("common",tool.name,{&body,&tool},[&]{ return bool(own(fx_common(a,b,&error))); });
            }
            check("overlap",tool.name,{&body,&tool},[&]{ double volume; return fx_overlap(shape,other,&volume,&error) != 0; });
        }
        // Nobody else either.
        std::vector<Body *> all;
        for (auto &other : bodies) all.push_back(&other);
        check("anything on",body.name,all,[]{ return true; });
    }
    remove(file.c_str());
    remove((file+".out").c_str());
    int changed = 0;
    for (const auto &[name,count] : counts) {
        printf("%s: %d done, %d refused, %d changed\n",name.c_str(),count.good,count.refused,count.changed);
        changed += count.changed;
    }
    printf(changed ? "FAILED: inputs changed\n" : "Inputs of every operation stay as they were\n");
    return changed != 0;
}
