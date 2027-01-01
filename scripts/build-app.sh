#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
occt="$(brew --prefix opencascade)"
cmake -S engine -B build/engine -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=27.0 -DCMAKE_PREFIX_PATH="$occt"
cmake --build build/engine --parallel 2
staging="$(mktemp -d /private/tmp/otriform-build.XXXXXXXX)"
trap 'rm -r -- "$staging"' EXIT
bundle="$staging/Otriform.app/Contents"
mkdir -p "$bundle/MacOS" "$bundle/Resources"
cp examples/Transmision.otriform "$bundle/Resources/"
cp app/Info.plist "$bundle/Info.plist"
cp app/Otriform.icns "$bundle/Resources/"
link=(-L "$occt/lib" -lTKHLR -lTKGeomAlgo -lTKPrim -lTKBO -lTKFillet -lTKOffset -lTKMesh -lTKDESTEP -lTKDESTL -lTKShHealing
      -lTKernel -lTKMath -lTKGeomBase -lTKXSBase -lTKBRep -lTKG3d -lTKTopAlgo -lc++)
compile=(-j 2 -module-cache-path build/swift-cache -swift-version 5 -target arm64-apple-macosx27.0 -O
         -I engine/include app/*.swift build/engine/libOtriformEngine.a)
swiftc "${compile[@]}" "${link[@]}" -o "$bundle/MacOS/Otriform"
if [[ -x build/mcp/debug/OtriformMCP ]]; then
    mkdir -p "$bundle/Helpers"
    cp build/mcp/debug/OtriformMCP "$bundle/Helpers/otriform-mcp-server"
    for resources in build/mcp/debug/*.bundle; do
        if [[ -d "$resources" ]]; then
            cp -R "$resources" "$bundle/Helpers/"
        fi
    done
    codesign --force --sign - "$bundle/Helpers/otriform-mcp-server"
fi
python3 scripts/bundle-libraries.py "$bundle" "$occt/lib" "$(brew --prefix)/lib"
codesign --verify --deep --strict "$staging/Otriform.app"
rm -rf build/Otriform.app # leftovers of the previous build would break the signature
ditto --noextattr "$staging/Otriform.app" build/Otriform.app
touch build/Otriform.app # otherwise macOS keeps showing the cached icon of the previous build
ditto -c -k --keepParent --norsrc "$staging/Otriform.app" build/Otriform-arm64.zip
if [[ "${1:-}" == "--test" ]]; then
    if [[ "${OTRIFORM_TEST_CODEX:-}" == 1 && ! -x "$bundle/Helpers/otriform-mcp-server" ]]; then
        echo "Compila OtriformMCP antes de probar Codex." >&2
        exit 1
    fi
    ctest --test-dir build/engine --output-on-failure
    build/engine/otriform-check "$staging"
    python3 tests/stl_check.py "$staging/plate.stl"
    swiftc "${compile[@]}" -D OTRIFORM_TEST tests/*.swift "${link[@]}" -o "$staging/workspace-check"
    # Keeps the test session out of the real Application Support folder.
    CFFIXED_USER_HOME="$staging" OTRIFORM_TEST_HELPER="$bundle/Helpers/otriform-mcp-server" "$staging/workspace-check" "$staging/workspace.stl"
    python3 tests/stl_check.py "$staging/workspace.stl"
fi
