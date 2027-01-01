// Phase 29, fifth delivery: a section swept along a path, and a solid through several sections, with or without guides.
#include "internal.hpp"

#include <BRepAdaptor_CompCurve.hxx>
#include <BRepAlgoAPI_Check.hxx>
#include <BRepBuilderAPI_MakeEdge.hxx>
#include <BRepBuilderAPI_MakeFace.hxx>
#include <BRepBuilderAPI_MakeSolid.hxx>
#include <BRepBuilderAPI_MakeWire.hxx>
#include <BRepBuilderAPI_Sewing.hxx>
#include <BRepBuilderAPI_Transform.hxx>
#include <BRepCheck_Analyzer.hxx>
#include <BRepExtrema_DistShapeShape.hxx>
#include <BRepGProp.hxx>
#include <BRepLib.hxx>
#include <BRepOffsetAPI_MakePipeShell.hxx>
#include <BRepOffsetAPI_ThruSections.hxx>
#include <BRepTools_WireExplorer.hxx>
#include <BRep_Tool.hxx>
#include <GProp_GProps.hxx>
#include <GCPnts_AbscissaPoint.hxx>
#include <GeomAPI_ProjectPointOnCurve.hxx>
#include <GeomAdaptor_Curve.hxx>
#include <GeomConvert.hxx>
#include <GeomConvert_CompCurveToBSplineCurve.hxx>
#include <GeomFill_BSplineCurves.hxx>
#include <Geom_BSplineCurve.hxx>
#include <Geom_BSplineSurface.hxx>
#include <Geom_Line.hxx>
#include <Geom_TrimmedCurve.hxx>
#include <ShapeBuild_ReShape.hxx>
#include <ShapeUpgrade_ShapeDivideContinuity.hxx>
#include <TopExp.hxx>
#include <TopExp_Explorer.hxx>
#include <TopoDS.hxx>
#include <gp_Circ.hxx>

#include <algorithm>
#include <numbers>

using namespace otriform;

namespace {
using Curve = opencascade::handle<Geom_BSplineCurve>;

TopoDS_Wire placedSection(const FXSection &section) {
    const auto &f = section.frame;
    const gp_Vec u(f.u.x,f.u.y,f.u.z), v(f.v.x,f.v.y,f.v.z);
    coordinate(f.origin.x); coordinate(f.origin.y); coordinate(f.origin.z);
    if (u.Magnitude() < 0.5 || v.Magnitude() < 0.5 || std::abs(u.Dot(v)) > 1e-6) throw std::runtime_error("Marco de sección no válido");
    const gp_Ax3 axes(gp_Pnt(f.origin.x,f.origin.y,f.origin.z),gp_Dir(u.Crossed(v)),gp_Dir(u));
    TopoDS_Wire flat;
    if (section.round) {
        const auto &c = section.circle;
        dimension(c.radius); coordinate(c.u); coordinate(c.v);
        flat = BRepBuilderAPI_MakeWire(BRepBuilderAPI_MakeEdge(gp_Circ(gp_Ax2(gp_Pnt(c.u,c.v,0),gp::DZ()),c.radius)).Edge()).Wire();
    } else {
        flat = profileWire(0,section.loop,true);
    }
    gp_Trsf placement;
    placement.SetDisplacement(gp_Ax3(),axes);
    return TopoDS::Wire(BRepBuilderAPI_Transform(flat,placement,true).Shape());
}

TopoDS_Wire route(const FXRoute &r) {
    if (r.space) return pathWire(r.space);
    if (!r.flat) throw std::runtime_error("Falta la trayectoria");
    return profileWire(r.plane,*r.flat,false,true);
}

gp_Pnt centre(const TopoDS_Wire &wire) {
    GProp_GProps props;
    BRepGProp::LinearProperties(wire,props);
    return props.CentreOfMass();
}

/// The whole wire as one curve, from the vertex where it starts.
Curve joined(const TopoDS_Wire &wire) {
    GeomConvert_CompCurveToBSplineCurve all;
    for (BRepTools_WireExplorer edge(wire); edge.More(); edge.Next()) {
        double first = 0, last = 0;
        const auto curve = BRep_Tool::Curve(edge.Current(),first,last);
        if (curve.IsNull()) throw std::runtime_error("Contorno no válido");
        auto piece = GeomConvert::CurveToBSplineCurve(new Geom_TrimmedCurve(curve,first,last));
        if (edge.Orientation() == TopAbs_REVERSED) piece->Reverse();
        if (!all.Add(piece,1e-6,true,false)) throw std::runtime_error("Contorno discontinuo");
    }
    return all.BSplineCurve();
}

Curve part(const Curve &curve, double from, double to) {
    Curve result = Curve::DownCast(curve->Copy());
    result->Segment(from,to);
    return result;
}

/// Between two places of a closed curve, going forwards; the whole loop when both are the same place.
Curve arc(const Curve &curve, double from, double to) {
    const double first = curve->FirstParameter(), last = curve->LastParameter(), small = (last - first) * 1e-9;
    if (to > from + small) return part(curve,from,to);
    const bool head = last - from > small, tail = to - first > small;
    if (!head) return tail ? part(curve,first,to) : Curve::DownCast(curve->Copy());
    if (!tail) return part(curve,from,last);
    GeomConvert_CompCurveToBSplineCurve both(part(curve,from,last));
    if (!both.Add(part(curve,first,to),1e-6,true,false)) throw std::runtime_error("No se pudo partir la sección");
    return both.BSplineCurve();
}

/// Where a curve turns a corner, as fractions of its length.
std::vector<double> corners(const Curve &curve) {
    std::vector<double> result;
    const GeomAdaptor_Curve line(curve);
    const double length = GCPnts_AbscissaPoint::Length(line);
    const double small = (curve->LastParameter() - curve->FirstParameter()) * 1e-7;
    for (int i = curve->FirstUKnotIndex()+1; i < curve->LastUKnotIndex(); ++i) {
        const double t = curve->Knot(i);
        gp_Pnt p;
        gp_Vec a, b;
        curve->D1(t - small,p,a);
        curve->D1(t + small,p,b);
        if (a.Magnitude() > 1e-9 && b.Magnitude() > 1e-9 && a.Angle(b) > 0.01)
            result.push_back(GCPnts_AbscissaPoint::Length(line,curve->FirstParameter(),t) / length);
    }
    return result;
}

/// The pieces of a curve between fractions of its length.
std::vector<Curve> cut(const Curve &curve, const std::vector<double> &at) {
    const GeomAdaptor_Curve line(curve);
    const double length = GCPnts_AbscissaPoint::Length(line);
    std::vector<double> places{curve->FirstParameter()};
    for (double f : at) {
        GCPnts_AbscissaPoint place(line,f*length,curve->FirstParameter());
        if (!place.IsDone()) throw std::runtime_error("No se pudo medir una sección");
        places.push_back(place.Parameter());
    }
    places.push_back(curve->LastParameter());
    std::vector<Curve> result;
    for (size_t i = 0; i + 1 < places.size(); ++i) result.push_back(part(curve,places[i],places[i+1]));
    return result;
}

/// The vector of the area of a closed wire: which way it goes round.
gp_Vec around(const TopoDS_Wire &wire) {
    const BRepAdaptor_CompCurve curve(wire);
    const double first = curve.FirstParameter(), last = curve.LastParameter();
    const gp_Pnt c = centre(wire);
    gp_Vec sum(0,0,0);
    constexpr int samples = 256;
    for (int i = 0; i < samples; ++i) {
        const gp_Vec a(c,curve.Value(first + (last-first)*i/samples)), b(c,curve.Value(first + (last-first)*(i+1)/samples));
        sum += a.Crossed(b);
    }
    return sum;
}

FXShape *solid(const TopoDS_Shape &shape, const Faces &faces, bool spline) {
    if (shape.IsNull() || !BRepCheck_Analyzer(shape).IsValid() || !BRepAlgoAPI_Check(shape).IsValid())
        throw std::runtime_error("El resultado se corta a sí mismo o no cierra: suaviza la trayectoria o revisa las secciones");
    GProp_GProps props;
    BRepGProp::VolumeProperties(shape,props);
    if (props.Mass() < 1e-9) throw std::runtime_error("Las secciones no encierran ningún volumen");
    return checked(shape,faces,false,spline);
}

/// A surface through all the sections, keeping the vertex of each one where the person put it.
FXShape *smooth(std::vector<TopoDS_Wire> wires, bool spline) {
    std::vector<int> counts;
    for (const auto &wire : wires) {
        int n = 0;
        for (BRepTools_WireExplorer e(wire); e.More(); e.Next()) ++n;
        counts.push_back(n);
    }
    BRepOffsetAPI_ThruSections loft(true,wires.size() == 2);
    loft.CheckCompatibility(std::adjacent_find(counts.begin(),counts.end(),std::not_equal_to<>()) != counts.end());
    for (const auto &wire : wires) loft.AddWire(wire);
    loft.Build();
    if (!loft.IsDone()) throw std::runtime_error("Las secciones no admiten esta transición");
    Faces faces;
    nameRole(faces,loft.FirstShape(),Start);
    nameRole(faces,loft.LastShape(),End);
    uint32_t side = 0;
    for (TopExp_Explorer face(loft.Shape(),TopAbs_FACE); face.More(); face.Next())
        if (!faces.Contains(face.Current())) nameRole(faces,face.Current(),Side + side++);
    return solid(loft.Shape(),faces,spline);
}

/// Patches between each pair of sections and each pair of neighbouring guides: the guides are edges of the surface.
FXShape *guided(const std::vector<TopoDS_Wire> &wires, const std::vector<TopoDS_Wire> &guides) {
    const size_t n = wires.size(), g = guides.size();
    std::vector<Curve> sections;
    for (const auto &wire : wires) sections.push_back(joined(wire));
    std::vector<Curve> lines;
    std::vector<std::vector<double>> on(g,std::vector<double>(n)), along(g,std::vector<double>(n));
    for (size_t k = 0; k < g; ++k) {
        Curve line = joined(guides[k]);
        const auto which = "La guía " + std::to_string(k+1);
        std::vector<gp_Pnt> met;
        for (size_t i = 0; i < n; ++i) {
            const auto place = which + " no cruza la sección " + std::to_string(i+1);
            BRepExtrema_DistShapeShape near(guides[k],wires[i]);
            if (!near.IsDone() || near.NbSolution() < 1 || near.Value() > 0.001) throw std::runtime_error(place);
            const gp_Pnt p = near.PointOnShape2(1);
            for (int s = 2; s <= near.NbSolution(); ++s)
                if (near.PointOnShape2(s).Distance(p) > 0.01)
                    throw std::runtime_error(which + " toca más de una vez la sección " + std::to_string(i+1));
            GeomAPI_ProjectPointOnCurve onSection(p,sections[i]), onLine(p,line);
            if (!onSection.NbPoints() || !onLine.NbPoints()) throw std::runtime_error(place);
            on[k][i] = onSection.LowerDistanceParameter();
            along[k][i] = onLine.LowerDistanceParameter();
        }
        if (along[k][1] < along[k][0]) {
            for (auto &t : along[k]) t = line->ReversedParameter(t);
            line->Reverse();
        }
        for (size_t i = 1; i < n; ++i)
            if (along[k][i] - along[k][i-1] < 1e-9) throw std::runtime_error(which + " no cruza las secciones en orden");
        lines.push_back(line);
    }
    // The guides in the order they are met going round the first section; every other one must agree.
    std::vector<size_t> order(g);
    for (size_t k = 0; k < g; ++k) order[k] = k;
    std::sort(order.begin(),order.end(),[&](size_t a, size_t b) { return on[a][0] < on[b][0]; });
    for (size_t i = 0; i < n; ++i) {
        int turns = 0;
        for (size_t k = 0; k < g; ++k) {
            const double here = on[order[k]][i], next = on[order[(k+1)%g]][i];
            if (g > 1 && std::abs(next - here) < 1e-7) throw std::runtime_error("Dos guías cruzan una sección en el mismo punto");
            if (next <= here) ++turns;
        }
        if (turns != 1) throw std::runtime_error("Las guías se cruzan entre sí en la sección " + std::to_string(i+1));
    }
    // Between two guides, every section is cut at the corners of any of them, so that no patch is creased and the
    // corners of one meet the matching places of the others.
    std::vector<std::vector<std::vector<Curve>>> arcs(g,std::vector<std::vector<Curve>>(n));
    for (size_t k = 0; k < g; ++k) {
        std::vector<Curve> whole;
        std::vector<double> at;
        for (size_t i = 0; i < n; ++i) {
            whole.push_back(arc(sections[i],on[order[k]][i],on[order[(k+1)%g]][i]));
            for (double f : corners(whole[i])) at.push_back(f);
        }
        // A single guide closes the loop: it takes at least two pieces for a face not to meet itself.
        if (g == 1) for (double f : {0.25,0.5,0.75}) at.push_back(f);
        std::sort(at.begin(),at.end());
        std::vector<double> kept;
        for (double f : at)
            if (f > 0.002 && f < 0.998 && (kept.empty() || f - kept.back() > 0.002)) kept.push_back(f);
        if (kept.size() > 255) throw std::runtime_error("Las secciones tienen demasiadas esquinas");
        for (size_t i = 0; i < n; ++i) arcs[k][i] = cut(whole[i],kept);
    }
    const auto straight = [](const gp_Pnt &a, const gp_Pnt &b) {
        return GeomConvert::CurveToBSplineCurve(new Geom_TrimmedCurve(new Geom_Line(a,gp_Dir(gp_Vec(a,b))),0,a.Distance(b)));
    };
    BRepBuilderAPI_Sewing sewing(1e-5);
    std::vector<std::pair<TopoDS_Face,uint32_t>> made;
    for (size_t i = 0; i + 1 < n; ++i)
        for (size_t k = 0; k < g; ++k) {
            const size_t a = order[k], b = order[(k+1)%g], pieces = arcs[k][i].size();
            for (size_t m = 0; m < pieces; ++m) {
                const Curve bottom = arcs[k][i][m], top = arcs[k][i+1][m];
                const Curve right = m + 1 == pieces ? part(lines[b],along[b][i],along[b][i+1])
                    : straight(bottom->EndPoint(),top->EndPoint());
                const Curve left = m == 0 ? part(lines[a],along[a][i],along[a][i+1])
                    : straight(bottom->StartPoint(),top->StartPoint());
                // Coons needs four poles each way, which a straight side does not have yet.
                for (const auto &curve : {bottom,right,top,left}) if (curve->Degree() < 3) curve->IncreaseDegree(3);
                GeomFill_BSplineCurves patch(bottom,right,top,left,GeomFill_CoonsStyle);
                BRepBuilderAPI_MakeFace face(patch.Surface(),1e-7);
                if (!face.IsDone()) throw std::runtime_error("No se pudo construir la superficie entre las secciones " + std::to_string(i+1) + " y " + std::to_string(i+2));
                made.push_back({face.Face(),Side + uint32_t(4096*i + 256*a + m)});
            }
        }
    for (size_t end : {size_t(0),n-1}) {
        BRepBuilderAPI_MakeWire rim;
        for (size_t k = 0; k < g; ++k)
            for (const auto &piece : arcs[k][end]) rim.Add(BRepBuilderAPI_MakeEdge(piece).Edge());
        BRepBuilderAPI_MakeFace cap(rim.Wire(),true);
        if (!cap.IsDone()) throw std::runtime_error("No se pudo tapar un extremo");
        made.push_back({cap.Face(),end ? End : Start});
    }
    for (const auto &[face,role] : made) sewing.Add(face);
    sewing.Perform();
    const auto sewn = sewing.SewedShape();
    TopExp_Explorer shells(sewn,TopAbs_SHELL);
    if (!shells.More() || sewing.NbFreeEdges()) throw std::runtime_error("La superficie no cierra: revisa que las guías sigan las secciones");
    BRepBuilderAPI_MakeSolid body(TopoDS::Shell(shells.Current()));
    TopoDS_Solid result = body.Solid();
    BRepLib::OrientClosedSolid(result);
    // A patch over corners of a section is creased there; one face for each smooth piece, as booleans expect.
    ShapeUpgrade_ShapeDivideContinuity divide(result);
    divide.SetBoundaryCriterion(GeomAbs_C1);
    divide.SetSurfaceCriterion(GeomAbs_C1);
    divide.Perform();
    const auto smooth = divide.Result();
    Faces faces;
    for (const auto &[face,role] : made) {
        const auto whole = sewing.IsModified(face) ? sewing.Modified(face) : TopoDS_Shape(face);
        for (TopExp_Explorer piece(divide.GetContext()->Apply(whole),TopAbs_FACE); piece.More(); piece.Next())
            nameRole(faces,piece.Current(),role);
    }
    return solid(smooth,faces,true);
}
}

extern "C" {

FXShape *fx_profile_sweep(const FXSection *section, const FXRoute *path, FXError *error) {
    return guarded(error,[&] {
        if (!section || !path) throw std::runtime_error("Faltan la sección o la trayectoria");
        auto profile = placedSection(*section);
        const auto spine = route(*path);
        const BRepAdaptor_CompCurve curve(spine);
        gp_Pnt start;
        gp_Vec tangent;
        curve.D1(curve.FirstParameter(),start,tangent);
        const auto &f = section->frame;
        const gp_Vec normal = gp_Vec(f.u.x,f.u.y,f.u.z).Crossed(gp_Vec(f.v.x,f.v.y,f.v.z));
        if (tangent.Magnitude() < 1e-9 || !normal.IsParallel(tangent,1e-3))
            throw std::runtime_error("El plano de la sección debe ser perpendicular al inicio de la trayectoria");
        gp_Trsf move;
        move.SetTranslation(centre(profile),start);
        profile = TopoDS::Wire(BRepBuilderAPI_Transform(profile,move,true).Shape());
        BRepOffsetAPI_MakePipeShell pipe(spine);
        pipe.SetMode(false);
        pipe.SetTransitionMode(BRepBuilderAPI_RightCorner);
        pipe.Add(profile);
        if (!pipe.IsReady()) throw std::runtime_error("La sección no admite esta trayectoria");
        pipe.Build();
        if (!pipe.IsDone() || !pipe.MakeSolid()) throw std::runtime_error("No se pudo barrer la sección: suaviza la trayectoria o usa una sección menor");
        Faces faces;
        nameRole(faces,pipe.FirstShape(),Start);
        nameRole(faces,pipe.LastShape(),End);
        uint32_t side = 0;
        for (BRepTools_WireExplorer edge(profile); edge.More(); edge.Next(), ++side) {
            uint32_t piece = 0;
            for (const auto &face : pipe.Generated(edge.Current())) nameRole(faces,face,Side + 256*side + piece++);
        }
        return solid(pipe.Shape(),faces,path->space ? path->space->splineCount > 0 : path->flat->splineCount > 0);
    });
}

FXShape *fx_guided_loft(const FXSection *sections, size_t count, const FXRoute *guides, size_t lines, FXError *error) {
    return guarded(error,[&] {
        if (!sections || count < 2 || count > 32) throw std::runtime_error("Usa entre 2 y 32 secciones");
        if (lines > 16 || (lines && !guides)) throw std::runtime_error("Usa como máximo 16 guías");
        std::vector<TopoDS_Wire> wires;
        bool spline = false;
        for (size_t i = 0; i < count; ++i) {
            wires.push_back(placedSection(sections[i]));
            spline = spline || sections[i].loop.splineCount;
        }
        // All go round the same way, seen along the order of the sections, unless one is asked the other way.
        gp_Vec forward(centre(wires.front()),centre(wires.back()));
        if (forward.Magnitude() < 1e-6) forward = around(wires.front());
        for (size_t i = 0; i < count; ++i)
            if ((around(wires[i]).Dot(forward) < 0) != (sections[i].reversed != 0)) wires[i].Reverse();
        // Each starts at the vertex asked for, or at the one placed most like the start of the one before.
        gp_Vec before(0,0,0);
        for (size_t i = 0; i < count; ++i) {
            std::vector<TopoDS_Edge> edges;
            std::vector<gp_Vec> starts;
            const gp_Pnt c = centre(wires[i]);
            for (BRepTools_WireExplorer e(wires[i]); e.More(); e.Next()) {
                edges.push_back(e.Current());
                starts.push_back(gp_Vec(c,BRep_Tool::Pnt(e.CurrentVertex())));
            }
            size_t first = 0;
            if (sections[i].start >= 0) first = size_t(sections[i].start) % edges.size();
            else if (i)
                for (size_t k = 1; k < edges.size(); ++k)
                    if ((starts[k] - before).Magnitude() < (starts[first] - before).Magnitude() - 1e-9) first = k;
            before = starts[first];
            BRepBuilderAPI_MakeWire wire;
            for (size_t k = 0; k < edges.size(); ++k) wire.Add(edges[(first+k) % edges.size()]);
            wires[i] = wire.Wire();
        }
        for (size_t i = 1; i < count; ++i)
            if (centre(wires[i]).Distance(centre(wires[i-1])) < 0.001)
                throw std::runtime_error("Dos secciones seguidas ocupan el mismo lugar: usa un desfase");
        if (!lines) return smooth(wires,spline);
        std::vector<TopoDS_Wire> through;
        for (size_t k = 0; k < lines; ++k) through.push_back(route(guides[k]));
        return guided(wires,through);
    });
}

}
