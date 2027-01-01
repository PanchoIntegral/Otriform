#include "internal.hpp"
#include <BRepTools.hxx>
#include <BRep_Tool.hxx>
#include <Geom_BSplineCurve.hxx>
#include <Geom_SweptSurface.hxx>
#include <TopoDS.hxx>
#include <fstream>
#include <BRep_Builder.hxx>
#include <TopExp_Explorer.hxx>
#include <STEPControl_Reader.hxx>
#include <STEPControl_Writer.hxx>
#include <StlAPI_Writer.hxx>

using namespace otriform;

static TopoDS_Shape readSTEP(const char *path) {
    STEPControl_Reader reader;
    if (reader.ReadFile(path) != IFSelect_RetDone || reader.TransferRoots() == 0)
        throw std::runtime_error("STEP ilegible o sin geometría");
    return reader.OneShape();
}

// A body made with splines has to be measured and meshed as one after a round trip. STEP keeps the swept surfaces, and the
// B-Rep that a document stores carries this line after the shape, which Open CASCADE does not read. A B-Rep without it,
// as all those stored before splines, is treated as it always was.
static const std::string splineMark = "\nOTRIFORM-SPLINE\n";

static bool sweptFromSpline(const TopoDS_Shape &shape) {
    for (TopExp_Explorer it(shape, TopAbs_FACE); it.More(); it.Next()) {
        const auto surface = BRep_Tool::Surface(TopoDS::Face(it.Current()));
        const auto swept = opencascade::handle<Geom_SweptSurface>::DownCast(surface);
        if (swept.IsNull()) continue;
        const auto curve = opencascade::handle<Geom_BSplineCurve>::DownCast(swept->BasisCurve());
        if (!curve.IsNull() && curve->NbKnots() > 2) return true;
    }
    return false;
}

static bool writeBrep(const TopoDS_Shape &shape, const char *path, bool spline) {
    if (!BRepTools::Write(shape, path)) return false;
    return !spline || static_cast<bool>(std::ofstream(path, std::ios::app | std::ios::binary) << splineMark);
}

static bool marked(const char *path) {
    std::ifstream file(path, std::ios::binary | std::ios::ate);
    if (!file || file.tellg() < static_cast<std::streamoff>(splineMark.size())) return false;
    file.seekg(-static_cast<std::streamoff>(splineMark.size()), std::ios::end);
    std::string tail(splineMark.size(), 0);
    file.read(tail.data(), tail.size());
    return tail == splineMark;
}

int fx_split_step(const char *path, const char *folder, FXError *error) {
    return guarded(error, [&] {
        if (!path || !*path || !folder || !*folder) throw std::runtime_error("Ruta vacía");
        const auto shape = readSTEP(path);
        int count = 0;
        for (TopExp_Explorer it(shape, TopAbs_SOLID); it.More(); it.Next()) {
            if (count >= 512) throw std::runtime_error("El documento supera los 512 sólidos");
            const auto file = std::string(folder) + "/" + std::to_string(count++) + ".brep";
            if (!writeBrep(it.Current(), file.c_str(), sweptFromSpline(it.Current()))) throw std::runtime_error("Falló la extracción del sólido");
        }
        if (!count) throw std::runtime_error("El archivo no contiene sólidos");
        return count;
    });
}

FXShape *fx_import(const char *path, int brep, FXError *error) {
    return guarded(error, [&] {
        if (!path || !*path) throw std::runtime_error("Ruta vacía");
        if (brep) {
            BRep_Builder builder;
            TopoDS_Shape shape;
            if (!BRepTools::Read(shape, path, builder)) throw std::runtime_error("B-Rep ilegible");
            return checked(shape, numbered(shape, 0, FX_NEW), false, marked(path));
        }
        const auto shape = readSTEP(path);
        return checked(shape, numbered(shape, 0, FX_NEW), false, sweptFromSpline(shape));
    });
}
int fx_export(const FXShape *handle, const char *path, int format, double deflection, FXError *error) {
    return guarded(error, [&] {
        const auto &shape = shapeOf(handle);
        if (!path || !*path) throw std::runtime_error("Ruta vacía");
        if (format == 0) {
            STEPControl_Writer writer;
            if (writer.Transfer(detached(handle).shape, STEPControl_AsIs) == IFSelect_RetDone &&
                writer.Write(path) == IFSelect_RetDone) return 1;
        } else if (format == 1) {
            const auto meshed = detached(handle).shape;
            triangulate(meshed, deflection, false); // Export keeps the slow mesher: it holds the deflection asked for.
            StlAPI_Writer writer;
            writer.ASCIIMode() = false;
            if (writer.Write(meshed, path)) return 1;
        } else if (format == 2 && writeBrep(shape, path, handle->spline)) {
            return 1;
        }
        throw std::runtime_error("Falló la exportación");
    });
}
