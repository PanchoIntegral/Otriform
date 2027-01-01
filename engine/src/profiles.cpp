#include "internal.hpp"
#include <BRepBuilderAPI_Transform.hxx>
#include <numbers>
#include <BRepOffsetAPI_ThruSections.hxx>
#include <BRepOffsetAPI_MakePipeShell.hxx>
#include <BRepAdaptor_Curve.hxx>
#include <BRepAdaptor_CompCurve.hxx>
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
#include <BRepAlgoAPI_Check.hxx>
#include <BRep_Tool.hxx>
#include <GCPnts_AbscissaPoint.hxx>
#include <GCPnts_UniformAbscissa.hxx>
#include <Geom2dAPI_InterCurveCurve.hxx>
#include <Geom2d_Curve.hxx>
#include <GeomAPI.hxx>
#include <GeomAdaptor_Curve.hxx>
#include <Geom_BSplineCurve.hxx>
#include <NCollection_Array1.hxx>
#include <memory>
#include <string>
#include <Bnd_Box.hxx>
#include <TopExp_Explorer.hxx>
#include <TopoDS.hxx>
#include <gp_Circ.hxx>
#include <gp_Quaternion.hxx>
#include <gp_Elips.hxx>
#include <cmath>
#include <algorithm>

using namespace otriform;

namespace  {
using Curve = opencascade::handle<Geom_Curve>;

bool near(const TopoDS_Shape &a, const TopoDS_Shape &b) {
    BRepExtrema_DistShapeShape distance(a,b);
    if (!distance.IsDone()) throw std::runtime_error("No se pudieron comparar los contornos");
    return distance.Value()<0.001;
}

/// A spline of either kind, from `a` to `b`; `at` checks and places one of its poles.
template<class Spline, class At>
Curve splineCurve(const Spline &spline, const gp_Pnt &a, const gp_Pnt &b, At at) {
    const auto bad = [](const char *what) { throw std::runtime_error(std::string("Spline no válida: ")+what); };
    const int degree = spline.degree;
    if (!spline.poles || !spline.knots || !spline.mults) bad("faltan polos o nudos");
    if (degree<1 || degree>Geom_BSplineCurve::MaxDegree()) bad("grado fuera de rango");
    if (spline.poleCount<static_cast<size_t>(degree)+1 || spline.poleCount>130) bad("necesita entre grado + 1 y 130 polos"); // 128 spline points and both ends.
    if (spline.knotCount<2 || spline.knotCount>spline.poleCount) bad("número de nudos incorrecto");
    const int poleCount = static_cast<int>(spline.poleCount), knotCount = static_cast<int>(spline.knotCount);
    NCollection_Array1<gp_Pnt> poles(1,poleCount);
    for (int i=0; i<poleCount; ++i) {
        poles.SetValue(i+1,at(spline.poles[i]));
    }
    NCollection_Array1<double> knots(1,knotCount);
    NCollection_Array1<int> mults(1,knotCount);
    size_t sum = 0;
    for (int i=0; i<knotCount; ++i) {
        const bool end = i==0 || i==knotCount-1;
        if (!std::isfinite(spline.knots[i]) || (i && !(spline.knots[i]-spline.knots[i-1]>1e-9))) bad("los nudos deben crecer");
        if (end ? spline.mults[i]!=degree+1 : spline.mults[i]<1 || spline.mults[i]>degree)
            bad("multiplicidades incorrectas (los extremos llevan grado + 1)");
        knots.SetValue(i+1,spline.knots[i]);
        mults.SetValue(i+1,spline.mults[i]);
        sum += spline.mults[i];
    }
    if (sum!=spline.poleCount+degree+1) bad("las multiplicidades no corresponden a los polos");
    if (poles.Value(1).Distance(a)>1e-6 || poles.Value(poleCount).Distance(b)>1e-6)
        bad("sus extremos no coinciden con los vértices del lado");
    poles.SetValue(1,a); poles.SetValue(poleCount,b);
    return new Geom_BSplineCurve(poles,knots,mults,degree);
}

/// Parameters that cut a spline into pieces that turn less than 90 degrees, so that none can cross itself.
std::vector<double> cuts(const Geom_BSplineCurve &curve) {
    std::vector<double> result{curve.FirstParameter()};
    std::vector<std::pair<double,double>> turned; // Parameter and accumulated turn of the current smooth stretch.
    gp_Vec last;
    double total = 0;
    for (int knot=1; knot<curve.NbKnots(); ++knot) {
        const double a = curve.Knot(knot), b = curve.Knot(knot+1);
        for (int i=0; i<=64; ++i) {
            const double t = a+(b-a)*i/64;
            gp_Pnt at; gp_Vec tangent;
            curve.LocalD1(t,knot,knot+1,at,tangent);
            if (tangent.Magnitude()<1e-9) continue;
            if (last.Magnitude()>0) {
                const double angle = last.Angle(tangent);
                if (angle>std::numbers::pi/2) throw std::runtime_error("La spline retrocede sobre sí misma o tiene un pico");
                total += angle;
            }
            last = tangent;
            turned.push_back({t,total});
        }
        // A knot of full multiplicity may be a corner: pieces end there and the joint is checked as one between sides.
        if (knot+1<curve.NbKnots() && curve.Multiplicity(knot+1)<curve.Degree()) continue;
        const int parts = static_cast<int>(total/(std::numbers::pi*4/9))+1;
        int part = 1;
        for (const auto &[t,turn] : turned)
            if (part<parts && turn>=total*part/parts && t>result.back() && t<b) { result.push_back(t); ++part; }
        result.push_back(b);
        turned.clear(); last = gp_Vec(); total = 0;
    }
    return result;
}

/// Rejects a curve made of sides that crosses, touches or runs over itself.
void simple(int plane, const TopoDS_Wire &wire, bool closed) {
    const auto fail = [] { throw std::runtime_error("La curva se cruza o se toca a sí misma"); };
    const gp_Pln flat(gp::Origin(),normal(plane));
    struct Piece { TopoDS_Edge edge; opencascade::handle<Geom2d_Curve> flat; Bnd_Box box; };
    std::vector<Piece> pieces;
    for (TopExp_Explorer it(wire,TopAbs_EDGE); it.More(); it.Next()) {
        double first, last;
        const Curve curve = BRep_Tool::Curve(TopoDS::Edge(it.Current()),first,last);
        const auto spline = opencascade::handle<Geom_BSplineCurve>::DownCast(curve);
        const auto at = spline.IsNull() ? std::vector<double>{first,last} : cuts(*spline);
        for (size_t i=1; i<at.size(); ++i) {
            const Curve part = new Geom_TrimmedCurve(curve,at[i-1],at[i]);
            pieces.push_back({BRepBuilderAPI_MakeEdge(part).Edge(),GeomAPI::To2d(part,flat),{}});
            BRepBndLib::Add(pieces.back().edge,pieces.back().box);
            pieces.back().box.Enlarge(0.001);
        }
    }
    const size_t n = pieces.size();
    for (size_t i=0; i<n; ++i) for (size_t j=i+1; j<n; ++j) {
        const bool follows = j==i+1, wraps = closed && i==0 && j==n-1;
        if (!follows && !wraps) {
            if (!pieces[i].box.IsOut(pieces[j].box) && near(pieces[i].edge,pieces[j].edge)) fail();
            continue;
        }
        // Neighbours may only meet at the ends they share.
        const auto &a = pieces[i].flat, &b = pieces[j].flat;
        const auto allowed = [&](const gp_Pnt2d &p) {
            return (follows && p.Distance(a->EvalD0(a->LastParameter()))<0.01) ||
                   (wraps && p.Distance(a->EvalD0(a->FirstParameter()))<0.01);
        };
        Geom2dAPI_InterCurveCurve crossing(a,b,1e-7);
        for (int k=1; k<=crossing.NbPoints(); ++k) if (!allowed(crossing.Point(k))) fail();
        for (int k=1; k<=crossing.NbSegments(); ++k) {
            opencascade::handle<Geom2d_Curve> shared, other;
            crossing.Segment(k,shared,other);
            for (double f : {0.0,0.5,1.0})
                if (!allowed(shared->EvalD0(shared->FirstParameter()*(1-f)+shared->LastParameter()*f))) fail();
        }
    }
}

} // namespace
namespace otriform {
/// `closed` false is a path: count points and one side less. Paths with `exact` are checked for self-intersection even without splines.
TopoDS_Wire profileWire(int plane, const FXLoop &loop, bool closed, bool exact) {
    const FXPoint *points = loop.points;
    const size_t count = loop.count;
    const size_t least = !closed ? 2 : loop.splineCount ? 1 : 3;
    if (!points || count < least || count > 128)
        throw std::runtime_error("El perfil necesita entre 3 y 128 vértices");
    const size_t sides = closed ? count : count-1;
    if (loop.splineCount>sides || (loop.splineCount && !loop.splines)) throw std::runtime_error("Spline no válida: sobran o faltan splines");
    std::vector<const FXSpline *> splines(sides);
    for (size_t i=0; i<loop.splineCount; ++i) {
        const size_t side = loop.splines[i].side;
        if (side>=sides || splines[side]) throw std::runtime_error("Spline no válida: lado inexistente o repetido");
        splines[side] = &loop.splines[i];
    }
    BRepBuilderAPI_MakeWire wire;
    for (size_t i = 0; i < count; ++i) {
        const auto &p = points[i];
        coordinate(p.u); coordinate(p.v);
        for (size_t j = 0; j < i; ++j)
            if (std::hypot(p.u - points[j].u, p.v - points[j].v) < 0.001)
                throw std::runtime_error("Dos vértices coinciden o están a menos de 0.001 mm");
        if (i == sides) break;
        const auto &q = points[(i+1)%count];
        coordinate(q.u); coordinate(q.v);
        if (!std::isfinite(p.bulge) || std::abs(p.bulge)>1)
            throw std::runtime_error("Arco fuera de rango");
        auto a = point(plane,p.u,p.v), b = point(plane,q.u,q.v);
        if (splines[i]) {
            if (p.bulge != 0) throw std::runtime_error("Spline no válida: un lado no puede ser arco y spline");
            const auto curve = splineCurve(*splines[i],a,b,[plane](const FXPoint &pole) {
                coordinate(pole.u); coordinate(pole.v);
                return point(plane,pole.u,pole.v);
            });
            if (GCPnts_AbscissaPoint::Length(GeomAdaptor_Curve(curve))<0.001) throw std::runtime_error("Segmento demasiado corto");
            BRepBuilderAPI_MakeEdge edge(curve);
            if (!edge.IsDone()) throw std::runtime_error("Spline no válida");
            wire.Add(edge.Edge());
        }
        else if (a.Distance(b)<0.001) throw std::runtime_error("Segmento demasiado corto");
        else if (p.bulge == 0) wire.Add(BRepBuilderAPI_MakeEdge(a,b).Edge());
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
    if (loop.splineCount || exact) simple(plane,wire.Wire(),closed);
    return wire.Wire();
}
} // namespace otriform
namespace {

gp_Pnt spatial(const FXVector &p) {
    coordinate(p.x); coordinate(p.y); coordinate(p.z);
    return {p.x,p.y,p.z};
}

} // namespace
namespace otriform {
/// An open path in space that does not cross, touch or run over itself.
TopoDS_Wire pathWire(const FXPath3 *path) {
    if (!path || !path->points || path->count<2 || path->count>128)
        throw std::runtime_error("La trayectoria necesita entre 2 y 128 puntos");
    const size_t sides = path->count-1;
    if (path->splineCount>sides || (path->splineCount && !path->splines)) throw std::runtime_error("Spline no válida: sobran o faltan splines");
    std::vector<const FXSpline3 *> splines(sides);
    for (size_t i=0; i<path->splineCount; ++i) {
        const size_t side = path->splines[i].side;
        if (side>=sides || splines[side]) throw std::runtime_error("Spline no válida: lado inexistente o repetido");
        splines[side] = &path->splines[i];
    }
    std::vector<gp_Pnt> points;
    for (size_t i=0; i<path->count; ++i) {
        points.push_back(spatial(path->points[i]));
        for (size_t j=0; j<i; ++j)
            if (points[i].Distance(points[j])<0.001)
                throw std::runtime_error("Dos puntos coinciden o están a menos de 0.001 mm");
    }
    // `pieces` is the same path with its splines cut, so that one that crosses itself shows up between two of them.
    BRepBuilderAPI_MakeWire wire, pieces;
    for (size_t i=0; i<sides; ++i) {
        if (!splines[i]) {
            const auto edge = BRepBuilderAPI_MakeEdge(points[i],points[i+1]).Edge();
            wire.Add(edge); pieces.Add(edge);
        } else {
            const auto curve = splineCurve(*splines[i],points[i],points[i+1],spatial);
            if (GCPnts_AbscissaPoint::Length(GeomAdaptor_Curve(curve))<0.001) throw std::runtime_error("Segmento demasiado corto");
            wire.Add(BRepBuilderAPI_MakeEdge(curve).Edge());
            const auto at = cuts(*opencascade::handle<Geom_BSplineCurve>::DownCast(curve));
            for (size_t k=1; k<at.size(); ++k) pieces.Add(BRepBuilderAPI_MakeEdge(curve,at[k-1],at[k]).Edge());
        }
        if (!wire.IsDone() || !pieces.IsDone()) throw std::runtime_error("Trayectoria discontinua");
    }
    if (!BRepAlgoAPI_Check(pieces.Wire()).IsValid()) throw std::runtime_error("La trayectoria se cruza o se toca a sí misma");
    return wire.Wire();
}
} // namespace otriform
namespace {

TopoDS_Face contourFace(int plane, const FXLoop &loop) {
    BRepBuilderAPI_MakeFace face(profileWire(plane,loop,true), true);
    if (!face.IsDone() || !BRepCheck_Analyzer(face.Face()).IsValid())
        throw std::runtime_error("Revisa el contorno. No puede cruzarse, solaparse ni tener área nula");
    return face.Face();
}

/// Rejects a tube of this radius around the path that would fold or run into itself.
void roomFor(const TopoDS_Wire &spine, double radius) {
    const auto fail = [] { throw std::runtime_error("El barrido se cruza a sí mismo: reduce el radio o suaviza la trayectoria"); };
    std::vector<BRepAdaptor_Curve> curves;
    double length = 0;
    for (TopExp_Explorer it(spine,TopAbs_EDGE); it.More(); it.Next()) {
        curves.emplace_back(TopoDS::Edge(it.Current()));
        length += GCPnts_AbscissaPoint::Length(curves.back());
    }
    struct Sample { size_t curve; double t, step; gp_Pnt at; };
    std::vector<Sample> samples;
    for (size_t c=0; c<curves.size(); ++c) {
        const auto &curve = curves[c];
        const double a = curve.FirstParameter(), b = curve.LastParameter();
        // Curvature, sampled finely. shortcut: a peak narrower than 1/256 of a knot span could slip by.
        if (curve.GetType()!=GeomAbs_Line) {
            opencascade::handle<Geom_BSplineCurve> spline;
            if (curve.GetType()==GeomAbs_BSplineCurve) spline = curve.BSpline();
            const int spans = spline.IsNull() ? 1 : spline->NbKnots()-1;
            gp_Vec before;
            for (int s=0; s<spans; ++s) {
                const double from = spline.IsNull() ? a : spline->Knot(s+1), to = spline.IsNull() ? b : spline->Knot(s+2);
                for (int i=0; i<=256; ++i) {
                    gp_Pnt at; gp_Vec d1, d2;
                    if (spline.IsNull()) curve.D2(from+(to-from)*i/256,at,d1,d2);
                    else spline->LocalD2(from+(to-from)*i/256,s+1,s+2,at,d1,d2);
                    if (d1.Magnitude()<1e-9) continue;
                    if (i==0 && before.Magnitude()>0 && before.Angle(d1)>0.02)
                        throw std::runtime_error("La trayectoria tiene un quiebre dentro de una spline: pon ahí un vértice");
                    before = d1;
                    if (d1.Crossed(d2).Magnitude()*radius >= std::pow(d1.Magnitude(),3)) fail();
                }
            }
        }
        const int n = 2+static_cast<int>(1000*GCPnts_AbscissaPoint::Length(curve)/length);
        GCPnts_UniformAbscissa even(curve,n);
        if (!even.IsDone()) throw std::runtime_error("No se pudo medir la trayectoria");
        for (int i=c ? 2 : 1; i<=even.NbPoints(); ++i) {
            const double t = even.Parameter(i);
            samples.push_back({c,t,(b-a)/(even.NbPoints()-1),curve.Value(t)});
        }
    }
    // Two stretches run into each other where their distance has a minimum below the diameter.
    const int n = static_cast<int>(samples.size());
    const double spacing = length/1000;
    for (int i=0; i<n; ++i) for (int j=i+2; j<n; ++j) {
        double d = samples[i].at.Distance(samples[j].at);
        if (d >= 2*radius+spacing) continue;
        bool lowest = true;
        for (int x=std::max(i-1,0); lowest && x<=i+1; ++x)
            for (int y=j-1; lowest && y<=std::min(j+1,n-1); ++y)
                lowest = d <= samples[x].at.Distance(samples[y].at)+1e-9;
        if (!lowest) continue;
        Sample p = samples[i], q = samples[j];
        const auto &first = curves[p.curve], &second = curves[q.curve];
        for (int round=0; round<6; ++round) {
            p.step /= 4; q.step /= 4;
            const double s = p.t, t = q.t;
            for (int x=-4; x<=4; ++x) for (int y=-4; y<=4; ++y) {
                const double u = std::clamp(s+x*p.step,first.FirstParameter(),first.LastParameter());
                const double v = std::clamp(t+y*q.step,second.FirstParameter(),second.LastParameter());
                const double found = first.Value(u).Distance(second.Value(v));
                if (found<d) { d = found; p.t = u; q.t = v; }
            }
        }
        if (d < 2*radius) fail();
    }
}

FXShape *pipe(const TopoDS_Wire &spine, double radius, bool spline = false, bool discrete = false) {
    TopExp_Explorer edges(spine,TopAbs_EDGE);
    BRepAdaptor_Curve start(TopoDS::Edge(edges.Current()));
    gp_Pnt origin;
    gp_Vec tangent;
    start.D1(start.FirstParameter(),origin,tangent);
    if (tangent.Magnitude()<1e-9) throw std::runtime_error("La trayectoria no tiene dirección en su inicio: separa el segundo polo");
    gp_Circ circle(gp_Ax2(origin,gp_Dir(tangent)),radius);
    auto section = BRepBuilderAPI_MakeWire(BRepBuilderAPI_MakeEdge(circle).Edge()).Wire();
    BRepOffsetAPI_MakePipeShell sweep(spine);
    sweep.SetTransitionMode(BRepBuilderAPI_RightCorner);
    // Frenet turns with rounding noise where a spline in space is almost straight; a circle does not care how it turns.
    if (discrete) sweep.SetDiscreteMode();
    sweep.Add(section);
    sweep.Build();
    // Open CASCADE cannot mitre some corners next to a curve; that shows up as an invalid solid.
    if (!sweep.IsDone() || !sweep.MakeSolid() || !BRepCheck_Analyzer(sweep.Shape()).IsValid())
        throw std::runtime_error("Reduce el radio del barrido o suaviza la trayectoria");
    Faces faces;
    nameRole(faces,sweep.FirstShape(),Start);
    nameRole(faces,sweep.LastShape(),End);
    nameGrid(faces,sweep,spine,section,1);
    return checked(sweep.Shape(),faces,false,spline);
}

/// A sweep that is also checked against running into itself.
FXShape *checkedPipe(const TopoDS_Wire &spine, double radius, bool spline, bool discrete = false) {
    roomFor(spine,radius);
    std::unique_ptr<FXShape> result(pipe(spine,radius,spline,discrete));
    // Corners are mitred: a radius longer than a side leaves faces that cross.
    if (!BRepAlgoAPI_Check(result->shape).IsValid())
        throw std::runtime_error("El barrido se cruza a sí mismo: reduce el radio o suaviza la trayectoria");
    return result.release();
}

TopoDS_Wire circleWire(int plane, const FXBore &bore, const gp_Dir &axis) {
    dimension(bore.radius); coordinate(bore.u); coordinate(bore.v);
    gp_Circ circle(gp_Ax2(point(plane,bore.u,bore.v),axis),bore.radius);
    return BRepBuilderAPI_MakeWire(BRepBuilderAPI_MakeEdge(circle).Edge()).Wire();
}

FXShape *revolved(int plane, const TopoDS_Face &face, double degrees, size_t loops, bool spline = false) {
    Bnd_Box bounds;
    BRepBndLib::AddOptimal(face,bounds,false,false);
    double x,y,z,X,Y,Z;
    bounds.Get(x,y,z,X,Y,Z);
    if ((plane==2 ? y : x)<-1e-6) throw std::runtime_error("Dibuja el perfil a la derecha del eje V");
    gp_Ax1 axis(gp::Origin(),plane==0 ? gp::DY() : gp::DZ());
    BRepPrimAPI_MakeRevol maker(face,axis,degrees*std::numbers::pi/180);
    return checked(maker.Shape(),swept(maker.Revol(),face,{},loops),false,spline);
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
        if (!loops[i].points || loops[i].count<(loops[i].splineCount ? 1 : 3) || loops[i].count>128)
            throw std::runtime_error("El contorno " + std::to_string(i+1) + " está abierto o incompleto: necesita entre 3 y 128 vértices");
        total += loops[i].count;
    }
    if (total>128) throw std::runtime_error("Máximo de 128 vértices entre todos los contornos");

    Boundaries result;
    std::vector<gp_Pnt> samples;
    std::vector<std::vector<std::pair<TopoDS_Shape,Bnd_Box>>> edges;
    for (size_t i=0; i<count+holes; ++i) {
        if (i<count) {
            result.faces.push_back(contourFace(plane,loops[i]));
            samples.push_back(point(plane,loops[i].points[0].u,loops[i].points[0].v));
        } else {
            const auto &bore = bores[i-count];
            result.faces.push_back(BRepBuilderAPI_MakeFace(circleWire(plane,bore,normal(plane)),true).Face());
            samples.push_back(point(plane,bore.u+bore.radius,bore.v));
        }
        edges.emplace_back();
        for (TopExp_Explorer it(result.faces[i],TopAbs_EDGE); it.More(); it.Next()) {
            Bnd_Box box;
            BRepBndLib::Add(it.Current(),box);
            box.Enlarge(0.001);
            edges[i].push_back({it.Current(),box});
        }
    }
    const auto touches = [](const auto &a, const auto &b) { return !a.second.IsOut(b.second) && near(a.first,b.first); };
    for (size_t i=0; i<edges.size(); ++i) {
        // Crossings are rejected by polygonFace; this finds a contour that touches itself.
        const size_t n = edges[i].size();
        for (size_t a=0; a<n; ++a) for (size_t b=a+2; b<n; ++b)
            if (!(a==0 && b==n-1) && touches(edges[i][a],edges[i][b]))
                throw std::runtime_error("El contorno " + std::to_string(i+1) + " se cruza o se toca a sí mismo");
        for (size_t j=0; j<i; ++j) for (const auto &a : edges[i]) for (const auto &b : edges[j])
            if (touches(a,b)) throw std::runtime_error("Los contornos " + std::to_string(j+1) + " y " + std::to_string(i+1) +
                                                    " se cruzan, se tocan o coinciden");
    }
    const auto inside = [&](size_t i, size_t j) {
        return BRepClass_FaceClassifier(result.faces[j],samples[i],1e-7).State()==TopAbs_IN;
    };
    for (size_t i=0; i<edges.size(); ++i) {
        // Boundaries never cross, so the smallest container is the one that lies inside the others.
        int parent = -1;
        for (size_t j=0; j<edges.size(); ++j)
            if (j!=i && inside(i,j) && (parent<0 || inside(j,parent))) parent = static_cast<int>(j);
        result.parents.push_back(parent);
    }
    return result;
}
}

namespace otriform {
bool splined(const FXLoop *loops, size_t count) {
    return loops && std::any_of(loops,loops+count,[](const FXLoop &loop) { return loop.splineCount>0; });
}

TopoDS_Face polygonFace(int plane, const FXPoint *points, size_t count, const FXBore *bores, size_t holes) {
    if (count<3) throw std::runtime_error("El perfil necesita entre 3 y 128 vértices");
    const auto outline = contourFace(plane,{points,count,nullptr,0});
    if (!holes) return outline;
    if (!bores || holes>32) throw std::runtime_error("Máximo de 32 huecos");
    auto axis = BRepAdaptor_Surface(outline).Plane().Axis().Direction();
    BRepBuilderAPI_MakeFace ring(outline);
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

FXShape *prism(const TopoDS_Face &face, int plane, double height, const std::vector<uint32_t> &sides, size_t loops, bool spline) {
    dimension(height);
    gp_Vec displacement(normal(plane));
    displacement *= height;
    BRepPrimAPI_MakePrism maker(face, displacement);
    return checked(maker.Shape(), swept(maker.Prism(), face, sides, loops), false, spline);
}
} // namespace otriform

int fx_validate_path(int plane, const FXPoint *path, size_t count, FXError *error) {
    return guarded(error,[&] {
        profileWire(plane,{path,count,nullptr,0},false);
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
    return guarded(error,[&] { return prism(regionFace(plane,loops,count,bores,holes),plane,height,{},count,splined(loops,count)); });
}

FXShape *fx_revolve_region(int plane, const FXLoop *loops, size_t count, const FXBore *bores, size_t holes, double degrees, FXError *error) {
    return guarded(error,[&] {
        angle(degrees);
        const auto face = regionFace(plane,loops,count,bores,holes); // Rejects a missing array of loops.
        return revolved(plane,face,degrees,count,splined(loops,count));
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
        return pipe(profileWire(plane,{path,count,nullptr,0},false),radius);
    });
}

/// The wall alone, named, before it meets the body. It grows along +Z from the XY plane, or -Z, and is then placed on `axes`.
namespace otriform {
TopoDS_Shape ribTool(const FXLoop &path, const gp_Ax3 &axes, double thickness, int side, bool reversed,
                            double height, Faces &faces) {
    const auto spine = profileWire(0,path,false,true);
    const BRepAdaptor_CompCurve start(spine);
    gp_Pnt origin;
    gp_Vec tangent;
    start.D1(start.FirstParameter(),origin,tangent);
    if (tangent.Magnitude() < 1e-9) throw std::runtime_error("El trazado no tiene dirección en su inicio");
    const gp_Vec across = gp_Vec(gp::DZ()).Crossed(tangent.Normalized());
    const double high = side == 0 ? thickness/2 : side > 0 ? thickness : 0, low = high-thickness;
    const auto corner = [&](double offset, double z) { return origin.Translated(across*offset + gp_Vec(0,0,z)); };
    const double top = reversed ? -height : height;
    const auto section = BRepBuilderAPI_MakePolygon(corner(low,0),corner(high,0),corner(high,top),corner(low,top),true).Wire();
    BRepOffsetAPI_MakePipeShell sweep(spine);
    sweep.SetMode(gp::DZ());
    sweep.SetTransitionMode(BRepBuilderAPI_RightCorner);
    sweep.Add(section);
    sweep.Build();
    const char *folded = "Con ese espesor la nervadura se cruza consigo misma. Reduce el espesor o suaviza el trazado";
    if (!sweep.IsDone() || !sweep.MakeSolid() || !BRepCheck_Analyzer(sweep.Shape()).IsValid()
        || !BRepAlgoAPI_Check(sweep.Shape()).IsValid()) throw std::runtime_error(folded);
    Faces local;
    nameRole(local,sweep.FirstShape(),Start);
    nameRole(local,sweep.LastShape(),End);
    nameGrid(local,sweep,spine,section,4);
    gp_Trsf placement;
    placement.SetDisplacement(gp_Ax3(),axes);
    BRepBuilderAPI_Transform placed(sweep.Shape(),placement,true);
    faces = followed(local,placed);
    return placed.Shape();
}
} // namespace otriform

/// The places along `wire` as motions from its start. The turning is carried from one direction to the next in small
/// steps, so it does not depend on the curvature and does not jump where a side meets another.
static int motionsAlong(const TopoDS_Wire &wire, bool closed, int count, bool reversed, bool follow, double *out) {
    if (!out || count < 2 || count > 128) throw std::runtime_error("Usa entre 2 y 128 instancias");
    const BRepAdaptor_CompCurve curve(wire);
    const double first = curve.FirstParameter(), last = curve.LastParameter();
    const double length = GCPnts_AbscissaPoint::Length(curve);
    const auto sample = [&](double distance) {
        const double travelled = reversed ? length - distance : distance;
        GCPnts_AbscissaPoint at(curve,std::clamp(travelled,0.0,length),first);
        if (!at.IsDone()) throw std::runtime_error("No se pudo medir la trayectoria");
        gp_Pnt point;
        gp_Vec tangent;
        curve.D1(std::clamp(at.Parameter(),first,last),point,tangent);
        if (tangent.Magnitude() < 1e-9) throw std::runtime_error("La trayectoria no tiene dirección en algún punto");
        if (reversed) tangent.Reverse();
        return std::make_pair(point,tangent.Normalized());
    };
    const auto start = sample(0);
    gp_Quaternion turn;
    gp_Vec direction = start.second;
    const double spacing = length / (closed ? count : count - 1);
    constexpr int steps = 64;
    for (int i = 0; i < count; ++i) {
        const auto place = sample(std::min(i * spacing,length));
        for (int j = 1; i && j <= steps; ++j) {
            const auto next = sample(std::min((i - 1 + double(j)/steps) * spacing,length)).second;
            if (direction.Angle(next) > 3.1) throw std::runtime_error("La trayectoria invierte su dirección: no hay orientación definida");
            turn = gp_Quaternion(direction,next) * turn;
            direction = next;
        }
        gp_Trsf rotation;
        if (follow) rotation.SetRotation(turn);
        const gp_Pnt carried = start.first.Transformed(rotation);
        rotation.SetTranslationPart(rotation.TranslationPart() + (place.first.XYZ() - carried.XYZ()));
        for (int row = 1; row <= 3; ++row)
            for (int column = 1; column <= 4; ++column) out[i*12 + (row-1)*4 + column-1] = rotation.Value(row,column);
    }
    return 1;
}

int fx_path_motions(int plane, const FXLoop *path, int closed, int count, int reversed, int follow, double *out, FXError *error) {
    return guarded(error,[&] {
        if (!path) throw std::runtime_error("Falta la trayectoria");
        return motionsAlong(profileWire(plane,*path,closed != 0,!closed),closed != 0,count,reversed != 0,follow != 0,out);
    });
}

int fx_path3_motions(const FXPath3 *path, int count, int reversed, int follow, double *out, FXError *error) {
    return guarded(error,[&] { return motionsAlong(pathWire(path),false,count,reversed != 0,follow != 0,out); });
}

int fx_validate_curve_path(int plane, const FXLoop *path, FXError *error) {
    return guarded(error,[&] {
        if (!path) throw std::runtime_error("Falta la trayectoria");
        profileWire(plane,*path,false,true);
        return 1;
    });
}

FXShape *fx_sweep_curve(int plane, const FXLoop *path, double radius, FXError *error) {
    return guarded(error,[&] {
        dimension(radius);
        if (!path) throw std::runtime_error("Falta la trayectoria");
        return checkedPipe(profileWire(plane,*path,false,true),radius,path->splineCount);
    });
}

int fx_validate_path3(const FXPath3 *path, FXError *error) {
    return guarded(error,[&] {
        pathWire(path);
        return 1;
    });
}

FXShape *fx_sweep3(const FXPath3 *path, double radius, FXError *error) {
    return guarded(error,[&] {
        dimension(radius);
        const auto spine = pathWire(path);
        return checkedPipe(spine,radius,path->splineCount,path->splineCount);
    });
}
