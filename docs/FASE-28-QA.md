# Fase 28 · Aceptación y regresiones

## 28-E1 · tarea 28.05 · commit `24c2363`

**Resultado: devuelta.**

Equipo: Apple M5, macOS 27.2.1, Swift 6.4. Pantalla bloqueada (`CGSSessionScreenIsLocked`).

### Comandos y resultados

| Comando | Resultado |
|---|---|
| `cmake` + `ctest` (sección 13) | 2/2 |
| `swift build --package-path mcp --scratch-path build/mcp` | Aprobado |
| `scripts/build-app.sh --test` | Falla solo en `checkMetalSheet`: «La hoja de Metal se ve vacía» (bloqueada) |
| `OTRIFORM_TEST_CODEX=1 scripts/build-app.sh --test` | Igual, falla en `checkMetalSheet` |
| Lo mismo con una copia de `tests/` sin esa llamada | Aprobado completo, con cliente MCP de Codex |
| `codesign --verify --deep --strict` (app y copia del zip) | Aprobado |
| `tests/async_frames.py` (app, helper, pruebas) | 0 funciones fuera de marco |

### Criterios de la sección 4

| Criterio | Estado |
|---|---|
| Rectángulo libre 8; H/V 4; esquina fija 2; ancho y alto 0 | Aprobado |
| Restricción redundante: 0 y advertencia | Aprobado |
| Círculo 3, fijado 0, concéntricos 4 | Aprobado |
| Contradictoria conserva el último estado válido | Aprobado en el solucionador |
| Perfil de 128 vértices: resolución y rendimiento | Tiempos aprobados; **grados fallidos** (F4) |
| Las restricciones permanentes tienen prioridad | **Fallido** (F1, F2) |
| Diagnóstico coherente | **Fallido** (F4) |

### Criterios de entrega

| Criterio | Estado |
|---|---|
| Compila; motor, MCP | Aprobado |
| Pruebas de la app | **Fallido** con las regresiones nuevas; `checkMetalSheet` bloqueada |
| Documentos anteriores | Aprobado: 46 documentos de `examples/` y `tests/referencias/` (v1, v3, v7, v11) dan los mismos volúmenes y dimensiones (6 decimales) que la base `f0e6160` |
| Volúmenes | Aprobado: placa 100×60×10 con hueco Ø10, ancho 100 → 150 → 100 y reapertura, tolerancia 0,001 mm³ |
| Versión 12, versión 13 rechazada, fórmulas `c.<UUID>`, variantes | Aprobado |
| Propuestas del asistente | Aprobado: conserva restricciones o rechaza |
| Guardar, reabrir, deshacer, rehacer del documento | Aprobado por la suite |
| Interfaz a mano (ratón, teclado, VoiceOver) y STEP en app externa | **Omitido**: pantalla bloqueada |
| Asistente con modelo real | Omitido: usa la cuenta del usuario |
| Rendimiento registrado | Aprobado, `FASE-28-RENDIMIENTO.md` |
| Documentación actualizada | **Fallido**: `README.md` (fila 14.2) aún dice que falta la resolución simultánea; el tablero no está al día |

### Fallos

Las regresiones están en `tests/SketchRegressionChecks.swift`; se ejecutan al final de la suite y listan todos los fallos. F3 no tiene prueba automática porque la lógica vive dentro de la vista.

Base de los pasos: rectángulo P1(0,0), P2(40,0), P3(40,20), P4(0,20).

**F1 · Alta. Los campos numéricos saltan Rigidez y Punto fijo.**
1. Añade Rigidez a P1→P2.
2. En Dibujar, cambia Cuerda a 55 (o Dirección a 30).
3. Se acepta y el segmento «rígido» cambia. Con Punto fijo en P2, cambiar la cuerda de P1→P2 mueve P2.

Esperado: rechazo y último estado válido. Las reglas antiguas y el campo U/V sí rechazan.

**F2 · Alta. Un hueco con Punto fijo se mueve y cambia de radio.**
1. Añade un hueco, restríngelo con Punto fijo.
2. Cambia Centro U o Radio. Se acepta.

**F3 · Alta. Eliminar un punto traslada restricciones a otro segmento y deforma el perfil.**
1. Añade Paralelismo entre P1→P2 y P3→P4.
2. En Dibujar, elige P2 y «Eliminar punto».
3. Los tres puntos restantes se mueven: (−4,109; 8,381), (43,991; 22,037), (0,118; 9,581), en vez de (0,0), (40,20), (0,20).

Esperado: la restricción del segmento desaparecido se elimina (las reglas antiguas del lado previo ya se liberan).

**F4 · Alta. Grados de libertad incorrectos y candado verde falso.**
1. Polígono regular de 64 o 128 lados, radio 200, con distancia en cada lado y entre cada punto y el segundo siguiente (cuerpo rígido).
2. El diagnóstico da 2 grados; el mínimo posible es 3.
3. Con Punto fijo en P1 da 0 («Completamente definido»); queda 1 (puede girar).

Con 8, 16 y 32 lados es correcto. Posible causa: tolerancia absoluta 1e-7 del rango sobre un jacobiano por diferencias finitas.

**F5 · Media. Recortar ignora las restricciones que sí protegen las reglas antiguas.**
- Punto fijo en P2 y Recortar en P2: la restricción desaparece sin aviso.
- Rigidez en P1→P2 y Recortar en P2: el segmento «rígido» pasa de 40 a 39 mm (con distancia 1).

**F6 · Baja. Simetría ofrecida que siempre falla.** Elige P1, P2 y el segmento P1→P2: el botón se activa y al pulsarlo dice que apunta a geometría que no existe. `checkConstraints` la acepta y el solucionador no.

### Observaciones (no bloquean)

- H y V sobre el mismo lado, o coincidencia de puntos contiguos: el cambio se rechaza bien, pero el diagnóstico los llama compatibles y la interfaz dice «el ajuste no terminó».
- El estado MCP (`AgentFeature`) no expone restricciones ni sus UUID, así que un cliente MCP no puede descubrir `c.<UUID>`. El chat integrado sí. Corresponde a 28.26.
- Las instrucciones del catálogo para el asistente no mencionan las fórmulas `c.<UUID>`.
- Igualar el centro U de un hueco con el de otro igual renombra huecos y borra sus restricciones (geometría que después se rechaza al aplicar).
- Límite de 512 restricciones: hasta 220 ms en el hilo principal.
