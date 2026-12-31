#include "internal.hpp"
#include <BRepBuilderAPI_Transform.hxx>
#include <numbers>
#include <BRepOffsetAPI_ThruSections.hxx>
#include <BRepOffsetAPI_MakePipeShell.hxx>
#include <BRepAdaptor_Curve.hxx>
#include <GC_MakeArcOfCircle.hxx>
#include <Geom_TrimmedCurve.hxx>
#include <BRepAdaptor_Surface.hxx>
#include <BRepPrimAPI_MakeRevol.hxx>
#include <gp_Pln.hxx>
#include <BRepBndLib.hxx>
#include <BRepBuilderAPI_MakeEdge.hxx>
#include <BRepBuilderAPI_MakeFace.hxx>
#include <BRepBuilderAPI_MakePolygon.hxx>
#include <BRepBuilderAPI_MakeWire.hxx>
#include <BRepCheck_Analyzer.hxx>
#include <BRepPrimAPI_MakePrism.hxx>
#include <BRepTools.hxx>
#include <BRepClass_FaceClassifier.hxx>
#include <BRepExtrema_DistShapeShape.hxx>
#include <BRepGProp.hxx>
#include <GProp_GProps.hxx>
#include <string>
#include <Bnd_Box.hxx>
#include <TopExp_Explorer.hxx>
#include <TopoDS.hxx>
#include <gp_Circ.hxx>
#include <gp_Elips.hxx>
#include <cmath>
#include <algorithm>

using namespace otriform;

namespace  {
TopoDS_Wire profileWire(int plane, const FXPoint *points, size_t count, bool closed) {
    if (!points || count < (closed ? 3 : 2) || count > 128)
        throw std::runtime_error("El perfil necesita entre 3 y 128 vértices");
    BRepBuilderAPI_MakeWire wire;
    for (size_t i = 0; i < count; ++i) {
        const auto &p = points[i];
        coordinate(p.u); coordinate(p.v);
        for (size_t j = 0; j < i; ++j)
            if (std::hypot(p.u - points[j].u, p.v - points[j].v) < 0.001)
                throw std::runtime_error("Dos vértices coinciden o están a menos de 0.001 mm");
        if (!closed && i+1 == count) break;
        const auto &q = points[(i+1)%count];
        coordinate(q.u); coordinate(q.v);
        if (!std::isfinite(p.bulge) || std::abs(p.bulge)>1)
            throw std::runtime_error("Arco fuera de rango");
        auto a = point(plane,p.u,p.v), b = point(plane,q.u,q.v);
        if (a.Distance(b)<0.001) throw std::runtime_error("Segmento demasiado corto");
        if (p.bulge == 0) wire.Add(BRepBuilderAPI_MakeEdge(a,b).Edge());
        else {
            auto mid = point(plane,(p.u+q.u+(q.v-p.v)*p.bulge)/2,
                                    (p.v+q.v-(q.u-p.u)*p.bulge)/2);
            GC_MakeArcOfCircle arc(a,mid,b);
            if (!arc.IsDone()) throw std::runtime_error("Arco no válido");
            wire.Add(BRepBuilderAPI_MakeEdge(arc.Value()).Edge());
        }
        if (!wire.IsDone()) throw std::runtime_error("Contorno discontinuo");
    }
    if (!wire.IsDone()) throw std::runtime_error("No se pudo cerrar el perfil");
    return wire.Wire();
}

TopoDS_Wire circleWire(int plane, const FXBore &bore, const gp_Dir &axis) {
    dimension(bore.radius); coordinate(bore.u); coordinate(bore.v);
    gp_Circ circle(gp_Ax2(point(plane,bore.u,bore.v),axis),bore.radius);
    return BRepBuilderAPI_MakeWire(BRepBuilderAPI_MakeEdge(circle).Edge()).Wire();
}

FXShape *revolved(int plane, const TopoDS_Face &face, double degrees, size_t loops) {
    Bnd_Box bounds;
    BRepBndLib::AddOptimal(face,bounds,false,false);
    double x,y,z,X,Y,Z;
    bounds.Get(x,y,z,X,Y,Z);
    if ((plane==2 ? y : x)<-1e-6) throw std::runtime_error("Dibuja el perfil a la derecha del eje V");
    gp_Ax1 axis(gp::Origin(),plane==0 ? gp::DY() : gp::DZ());
    BRepPrimAPI_MakeRevol maker(face,axis,degrees*std::numbers::pi/180);
    return checked(maker.Shape(),swept(maker.Revol(),face,{},loops));
}

void angle(double degrees) {
    if (!std::isfinite(degrees) || degrees<0.01 || degrees>360)
        throw std::runtime_error("El ángulo debe estar entre 0.01 y 360 grados");
}

/// Loops and then bores, each as a face of its own, with the smallest one that contains it.
struct Boundaries { std::vector<TopoDS_Face> faces; std::vector<int> parents; };

Boundaries boundaries(int plane, const FXLoop *loops, size_t count, const FXBore *bores, size_t holes) {
    normal(plane);
    if ((count && !loops) || (holes && !bores) || !(count || holes)) throw std::runtime_error("No hay ningún contorno");
    if (holes>32) throw std::runtime_error("Máximo de 32 huecos");
    size_t total = 0;
    for (size_t i=0; i<count; ++i) {
        if (!loops[i].points || loops[i].count<3 || loops[i].count>128)
            throw std::runtime_error("El contorno " + std::to_string(i+1) + " está abierto o incompleto: necesita entre 3 y 128 vértices");
        total += loops[i].count;
    }
    if (total>128) throw std::runtime_error("Máximo de 128 vértices entre todos los contornos");

    Boundaries result;
    std::vector<gp_Pnt> samples;
    std::vector<double> areas;
    std::vector<std::vector<std::pair<TopoDS_Shape,Bnd_Box>>> edges;
    for (size_t i=0; i<count+holes; ++i) {
        if (i<count) {
            result.faces.push_back(polygonFace(plane,loops[i].points,loops[i].count,nullptr,0));
            samples.push_back(point(plane,loops[i].points[0].u,loops[i].points[0].v));
        } else {
            const auto &bore = bores[i-count];
            result.faces.push_back(BRepBuilderAPI_MakeFace(circleWire(plane,bore,normal(plane)),true).Face());
            samples.push_back(point(plane,bore.u+bore.radius,bore.v));
        }
        GProp_GProps properties;
        BRepGProp::SurfaceProperties(result.faces[i],properties);
        areas.push_back(std::abs(properties.Mass()));
        edges.emplace_back();
        for (TopExp_Explorer it(result.faces[i],TopAbs_EDGE); it.More(); it.Next()) {
            Bnd_Box box;
            BRepBndLib::Add(it.Current(),box);
            box.Enlarge(0.001);
            edges[i].push_back({it.Current(),box});
        }
    }
    const auto near = [](const auto &a, const auto &b) {
        if (a.second.IsOut(b.second)) return false;
        BRepExtrema_DistShapeShape distance(a.first,b.first);
        if (!distance.IsDone()) throw std::runtime_error("No se pudieron comparar los contornos");
        return distance.Value()<0.001;
    };
    for (size_t i=0; i<edges.size(); ++i) {
        // Crossings are rejected by polygonFace; this finds a contour that touches itself.
        const size_t n = edges[i].size();
        for (size_t a=0; a<n; ++a) for (size_t b=a+2; b<n; ++b)
            if (!(a==0 && b==n-1) && near(edges[i][a],edges[i][b]))
                throw std::runtime_error("El contorno " + std::to_string(i+1) + " se cruza o se toca a sí mismo");
        for (size_t j=0; j<i; ++j) for (const auto &a : edges[i]) for (const auto &b : edges[j])
            if (near(a,b)) throw std::runtime_error("Los contornos " + std::to_string(j+1) + " y " + std::to_string(i+1) +
                                                    " se cruzan, se tocan o coinciden");
    }
    for (size_t i=0; i<edges.size(); ++i) {
        int parent = -1;
        for (size_t j=0; j<edges.size(); ++j)
            if (j!=i && (parent<0 || areas[j]<areas[parent]) &&
                BRepClass_FaceClassifier(result.faces[j],samples[i],1e-7).State()==TopAbs_IN)
                parent = static_cast<int>(j);
        result.parents.push_back(parent);
    }
    return result;
}
}

namespace otriform {
TopoDS_Face polygonFace(int plane, const FXPoint *points, size_t count, const FXBore *bores, size_t holes) {
    BRepBuilderAPI_MakeFace face(profileWire(plane,points,count,true), true);
    if (!face.IsDone() || !BRepCheck_Analyzer(face.Face()).IsValid())
        throw std::runtime_error("Revisa el contorno. No puede cruzarse, solaparse ni tener área nula");
    if (!holes) return face.Face();
    if (!bores || holes>32) throw std::runtime_error("Máximo de 32 huecos");
    auto axis = BRepAdaptor_Surface(face.Face()).Plane().Axis().Direction();
    BRepBuilderAPI_MakeFace ring(face.Face());
    for (size_t i=0; i<holes; ++i) {
        for (size_t j=0; j<i; ++j)
            if (std::hypot(bores[j].u-bores[i].u,bores[j].v-bores[i].v) <= bores[i].radius+bores[j].radius)
                throw std::runtime_error("Los huecos no pueden tocarse ni solaparse");
        ring.Add(circleWire(plane,bores[i],axis.Reversed()));
    }
    if (!ring.IsDone() || !BRepCheck_Analyzer(ring.Face()).IsValid())
        throw std::runtime_error("El hueco debe quedar dentro del perfil sin tocar el borde");
    return ring.Face();
}

TopoDS_Face regionFace(int plane, const FXLoop *loops, size_t count, const FXBore *bores, size_t holes) {
    const auto all = boundaries(plane,loops,count,bores,holes);
    if (all.parents[0]!=-1) throw std::runtime_error("El primer contorno debe ser el borde exterior de la región");
    for (size_t i=1; i<all.parents.size(); ++i) {
        if (all.parents[i]<0) throw std::runtime_error("El contorno " + std::to_string(i+1) + " queda fuera del borde exterior");
        if (all.parents[i]) throw std::runtime_error("El contorno " + std::to_string(i+1) + " está dentro de un hueco: es otra región");
    }
    const auto axis = BRepAdaptor_Surface(all.faces[0]).Plane().Axis().Direction();
    if (all.faces.size()==1) return all.faces[0];
    BRepBuilderAPI_MakeFace ring(all.faces[0]);
    for (size_t i=1; i<all.faces.size(); ++i) {
        if (i>=count) { ring.Add(circleWire(plane,bores[i-count],axis.Reversed())); continue; }
        // Each contour face turns with its own wire; a hole has to turn against the boundary.
        auto wire = BRepTools::OuterWire(all.faces[i]);
        if (BRepAdaptor_Surface(all.faces[i]).Plane().Axis().Direction().Dot(axis)>0) wire.Reverse();
        ring.Add(wire);
    }
    if (!ring.IsDone() || !BRepCheck_Analyzer(ring.Face()).IsValid())
        throw std::runtime_error("No se pudo formar la región con estos contornos");
    return ring.Face();
}

FXShape *prism(const TopoDS_Face &face, int plane, double height, const std::vector<uint32_t> &sides, size_t loops) {
    dimension(height);
    gp_Vec displacement(normal(plane));
    displacement *= height;
    BRepPrimAPI_MakePrism maker(face, displacement);
    return checked(maker.Shape(), swept(maker.Prism(), face, sides, loops));
}
} // namespace otriform

int fx_validate_path(int plane, const FXPoint *path, size_t count, FXError *error) {
    return guarded(error,[&] {
        profileWire(plane,path,count,false);
        return 1;
    });
}

int fx_validate_polygon(int plane, const FXPoint *points, size_t count, const FXBore *bores, size_t holes, FXError *error) {
    return guarded(error, [&] {
        polygonFace(plane, points, count, bores, holes);
        return 1;
    });
}

FXShape *fx_extrude_polygon(int plane, const FXPoint *points, size_t count, const FXBore *bores, size_t holes, double height, FXError *error) {
    return guarded(error, [&] { return prism(polygonFace(plane, points, count, bores, holes), plane, height); });
}

FXShape *fx_ellipse(int plane, double u, double v, double ru, double rv, double height, FXError *error) {
    return guarded(error,[&] {
        coordinate(u); coordinate(v); dimension(ru); dimension(rv);
        auto major = ru >= rv ? point(plane,1,0) : point(plane,0,1);
        gp_Ax2 axes(point(plane,u,v),normal(plane),gp_Dir(major.XYZ()));
        gp_Elips curve(axes,std::max(ru,rv),std::min(ru,rv));
        auto wire = BRepBuilderAPI_MakeWire(BRepBuilderAPI_MakeEdge(curve).Edge()).Wire();
        return prism(BRepBuilderAPI_MakeFace(wire).Face(),plane,height);
    });
}

FXShape *fx_extrude(int plane, int circle, double u, double v,
                    double width, double length, double height, FXError *error) {
    return guarded(error, [&] {
        coordinate(u); coordinate(v); dimension(width);
        TopoDS_Wire wire;
        if (circle) {
            const gp_Circ curve(gp_Ax2(point(plane, u, v), normal(plane)), width);
            wire = BRepBuilderAPI_MakeWire(BRepBuilderAPI_MakeEdge(curve).Edge()).Wire();
        } else {
            dimension(length);
            BRepBuilderAPI_MakePolygon polygon(point(plane,u,v), point(plane,u+width,v),
                                                point(plane,u+width,v+length),
                                                point(plane,u,v+length), true);
            wire = polygon.Wire();
        }
        return prism(BRepBuilderAPI_MakeFace(wire).Face(), plane, height);
    });
}

FXShape *fx_revolve(int plane, const FXPoint *points, size_t count, const FXBore *bores, size_t holes, double degrees, FXError *error) {
    return guarded(error,[&] {
        angle(degrees);
        return revolved(plane,polygonFace(plane, points, count, bores, holes),degrees,1);
    });
}

int fx_regions(int plane, const FXLoop *loops, size_t count, const FXBore *bores, size_t holes, int *parents, FXError *error) {
    return guarded(error,[&] {
        if (!parents) throw std::runtime_error("Falta el resultado");
        const auto all = boundaries(plane,loops,count,bores,holes);
        std::copy(all.parents.begin(),all.parents.end(),parents);
        return 1;
    });
}

int fx_validate_region(int plane, const FXLoop *loops, size_t count, const FXBore *bores, size_t holes, FXError *error) {
    return guarded(error,[&] {
        regionFace(plane,loops,count,bores,holes);
        return 1;
    });
}

FXShape *fx_extrude_region(int plane, const FXLoop *loops, size_t count, const FXBore *bores, size_t holes, double height, FXError *error) {
    return guarded(error,[&] { return prism(regionFace(plane,loops,count,bores,holes),plane,height,{},count); });
}

FXShape *fx_revolve_region(int plane, const FXLoop *loops, size_t count, const FXBore *bores, size_t holes, double degrees, FXError *error) {
    return guarded(error,[&] {
        angle(degrees);
        return revolved(plane,regionFace(plane,loops,count,bores,holes),degrees,count);
    });
}

FXShape *fx_loft(int plane, const FXPoint *a, size_t na, const FXPoint *b, size_t nb, double height, FXError *error) {
    return guarded(error,[&] {
        dimension(height);
        auto first = BRepTools::OuterWire(polygonFace(plane,a,na,nullptr,0));
        auto last = BRepTools::OuterWire(polygonFace(plane,b,nb,nullptr,0));
        gp_Trsf shift;
        shift.SetTranslation(gp_Vec(normal(plane))*height);
        BRepOffsetAPI_ThruSections loft(true,true);
        loft.AddWire(first);
        last = TopoDS::Wire(BRepBuilderAPI_Transform(last,shift,true).Shape());
        loft.AddWire(last);
        loft.Build();
        if (!loft.IsDone()) throw std::runtime_error("Los perfiles no admiten esta transición");
        Faces faces;
        nameRole(faces,loft.FirstShape(),Start);
        nameRole(faces,loft.LastShape(),End);
        nameGrid(faces,loft,first,last,128);
        return checked(loft.Shape(),faces);
    });
}

FXShape *fx_sweep(int plane, const FXPoint *path, size_t count, double radius, FXError *error) {
    return guarded(error,[&] {
        dimension(radius);
        auto spine = profileWire(plane,path,count,false);
        TopExp_Explorer edges(spine,TopAbs_EDGE);
        BRepAdaptor_Curve start(TopoDS::Edge(edges.Current()));
        gp_Pnt origin;
        gp_Vec tangent;
        start.D1(start.FirstParameter(),origin,tangent);
        gp_Circ circle(gp_Ax2(origin,gp_Dir(tangent)),radius);
        auto section = BRepBuilderAPI_MakeWire(BRepBuilderAPI_MakeEdge(circle).Edge()).Wire();
        BRepOffsetAPI_MakePipeShell sweep(spine);
        sweep.SetTransitionMode(BRepBuilderAPI_RightCorner);
        sweep.Add(section);
        sweep.Build();
        if (!sweep.IsDone() || !sweep.MakeSolid()) throw std::runtime_error("Reduce el radio del barrido o suaviza la trayectoria");
        Faces faces;
        nameRole(faces,sweep.FirstShape(),Start);
        nameRole(faces,sweep.LastShape(),End);
        nameGrid(faces,sweep,spine,section,1);
        return checked(sweep.Shape(),faces);
    });
}
