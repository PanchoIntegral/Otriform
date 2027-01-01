#include "internal.hpp"
#include <BRepBndLib.hxx>
#include <BRepCheck_Analyzer.hxx>
#include <BRepGProp.hxx>
#include <BRepPrimAPI_MakeBox.hxx>
#include <BRepPrimAPI_MakeCylinder.hxx>
#include <Bnd_Box.hxx>
#include <GProp_GProps.hxx>
#include <TopExp_Explorer.hxx>
#include <cmath>

using namespace otriform;

namespace otriform {
void dimension(double value) {
    if (!std::isfinite(value) || value < 0.001 || value > 10000)
        throw std::runtime_error("La dimensión debe estar entre 0.001 y 10000 mm");
}
void coordinate(double value) {
    if (!std::isfinite(value) || std::abs(value) > 10000)
        throw std::runtime_error("Coordenada fuera de rango");
}
const TopoDS_Shape &shapeOf(const FXShape *handle) {
    if (!handle) throw std::runtime_error("Selecciona un cuerpo");
    return handle->shape;
}
FXMeasure measure(const TopoDS_Shape &shape, bool spline) {
    Bnd_Box bounds;
    BRepBndLib::AddOptimal(shape, bounds, false, false);
    FXMeasure result{};
    bounds.Get(result.min[0], result.min[1], result.min[2],
               result.max[0], result.max[1], result.max[2]);
    GProp_GProps properties;
    BRepGProp::VolumeProperties(shape, properties);
    result.volume = properties.Mass();
    // The default integration misses by several percent across the knots of a spline.
    // Volume only: asking Gauss-Kronrod for the centre too takes seconds.
    if (spline) {
        GProp_GProps exact;
        BRepGProp::VolumePropertiesGK(shape, exact, 1e-5, false, true);
        result.volume = exact.Mass();
    }
    const auto center = properties.CentreOfMass();
    center.Coord(result.center[0], result.center[1], result.center[2]);
    return result;
}
const FXMeasure &measured(const FXShape &shape) {
    if (!shape.size) shape.size = measure(shape.shape, shape.spline);
    return *shape.size;
}
FXShape *checked(TopoDS_Shape shape, const Faces &faces, bool assembly, bool spline) {
    if (shape.IsNull() || !BRepCheck_Analyzer(shape).IsValid())
        throw std::runtime_error("El resultado B-Rep no es válido");
    TopExp_Explorer solids(shape, TopAbs_SOLID);
    if (!solids.More()) throw std::runtime_error("La operación no produjo un sólido");
    auto solid = solids.Current();
    solids.Next();
    if (assembly) return new FXShape{shape,true,origins(shape,faces)};
    if (solids.More()) throw std::runtime_error("La operación debe producir un único sólido");
    const auto size = measure(solid, spline);
    if (!std::isfinite(size.volume) || size.volume <= 0)
        throw std::runtime_error("El volumen del sólido debe ser positivo");
    return new FXShape{solid,false,origins(solid,faces),{},size,spline};
}

gp_Dir normal(int plane) {
    switch (plane) {
        case 0: return gp::DZ();
        case 1: return gp::DY();
        case 2: return gp::DX();
        default: throw std::runtime_error("Plano no válido");
    }
}
gp_Pnt point(int plane, double u, double v, double d) {
    switch (plane) {
        case 0: return {u, v, d};
        case 1: return {u, d, v};
        case 2: return {d, u, v};
        default: throw std::runtime_error("Plano no válido");
    }
}
} // namespace otriform

FXShape *fx_box(double x, double y, double z, FXError *error) {
    return guarded(error, [&] {
        dimension(x); dimension(y); dimension(z);
        BRepPrimAPI_MakeBox box(x, y, z);
        Faces faces;
        uint32_t role = 0;
        for (const auto &face : {box.BottomFace(), box.TopFace(), box.BackFace(), box.FrontFace(), box.LeftFace(), box.RightFace()})
            nameRole(faces, face, ++role);
        return checked(box.Shape(), faces);
    });
}
FXShape *fx_cylinder(double radius, double height, FXError *error) {
    return guarded(error, [&] {
        dimension(radius); dimension(height);
        BRepPrimAPI_MakeCylinder cylinder(radius, height);
        Faces faces;
        nameRound(faces, cylinder.Cylinder());
        return checked(cylinder.Shape(), faces);
    });
}

int fx_measure(const FXShape *handle, FXMeasure *result, FXError *error) {
    return guarded(error, [&] {
        if (!result) throw std::runtime_error("Falta el resultado");
        shapeOf(handle);
        *result = measured(*handle);
        return 1;
    });
}

int fx_has_splines(const FXShape *shape) { return shape && shape->spline; }
void fx_free_shape(FXShape *shape) { delete shape; }
