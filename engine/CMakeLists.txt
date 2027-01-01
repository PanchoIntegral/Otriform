cmake_minimum_required(VERSION 3.25)
project(OtriformEngine LANGUAGES CXX)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)
find_package(OpenCASCADE REQUIRED)
add_library(OtriformEngine STATIC
    src/engine.cpp
    src/history.cpp
    src/profiles.cpp
    src/freeform.cpp
    src/operations.cpp
    src/mechanical.cpp
    src/mesh.cpp
    src/io.cpp
    src/drawing.cpp
    src/surfaces.cpp
)
target_compile_features(OtriformEngine PUBLIC cxx_std_20)
target_include_directories(OtriformEngine PUBLIC include PRIVATE "${OpenCASCADE_INCLUDE_DIR}")
target_link_libraries(OtriformEngine PUBLIC TKHLR TKGeomAlgo TKPrim TKBO TKFillet TKOffset TKMesh TKDESTEP TKDESTL TKShHealing)
include(CTest)
if(BUILD_TESTING)
    add_executable(otriform-unit tests/unit.cpp tests/origins.cpp tests/splines.cpp tests/details.cpp)
    target_link_libraries(otriform-unit PRIVATE OtriformEngine)
    add_test(NAME engine-unit COMMAND otriform-unit)

    add_executable(otriform-check tests/check.cpp)
    target_link_libraries(otriform-check PRIVATE OtriformEngine)
    add_test(NAME engine COMMAND otriform-check)

    # By hand, since it takes several minutes: cmake -S engine -B build/engine && cmake --build build/engine --target otriform-inputs && build/engine/otriform-inputs
    add_executable(otriform-inputs EXCLUDE_FROM_ALL tests/inputs.cpp)
    target_link_libraries(otriform-inputs PRIVATE OtriformEngine)
endif()
