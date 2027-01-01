#include "internal.hpp"
#include <BRepTools.hxx>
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

int fx_split_step(const char *path, const char *folder, FXError *error) {
    return guarded(error, [&] {
        if (!path || !*path || !folder || !*folder) throw std::runtime_error("Ruta vacía");
        const auto shape = readSTEP(path);
        int count = 0;
        for (TopExp_Explorer it(shape, TopAbs_SOLID); it.More(); it.Next()) {
            if (count >= 512) throw std::runtime_error("El documento supera los 512 sólidos");
            const auto file = std::string(folder) + "/" + std::to_string(count++) + ".brep";
            if (!BRepTools::Write(it.Current(), file.c_str())) throw std::runtime_error("Falló la extracción del sólido");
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
            return checked(shape, numbered(shape, 0, FX_NEW));
        }
        const auto shape = readSTEP(path);
        return checked(shape, numbered(shape, 0, FX_NEW));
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
        } else if (format == 2 && BRepTools::Write(shape, path)) {
            return 1;
        }
        throw std::runtime_error("Falló la exportación");
    });
}
