# Otriform · Plan maestro de integración

Este documento dirige las fases 27 a 35 con agentes especializados, un orquestador y un agente de pruebas independiente. [README.md](README.md) describe qué hace la app hoy. [README-AGENTES.md](README-AGENTES.md) conserva los encargos de las fases 21 a 26 como historial.

**Para empezar o continuar**, abre una sesión en la raíz del repositorio y escribe:

> Lee README-INTEGRACION.md, actúa como orquestador, despliega los agentes necesarios y comienza la primera fase pendiente. Integra cada entrega únicamente después de superar las pruebas.

**Trabajo en curso:** cierre de las fases 27 y 28. El código de ambas está en `main`. Las validaciones automáticas están aprobadas y en `main` local. Faltan las [pruebas manuales](README-ESTADO.md#pruebas-a-mano). No empieces 27.08 a 27.11: ya están implementadas.

1. [Tablero de progreso](#1-tablero-de-progreso)
2. [Agentes y turnos](#2-agentes-y-turnos)
3. [Protocolo del orquestador](#3-protocolo-del-orquestador)
4. [Fase 27 · Motor paramétrico](#4-fase-27--motor-paramétrico-profesional)
5. [Fases 28 a 35](#5-fases-28-a-35)
6. [Pruebas y aceptación](#6-pruebas-y-aceptación)
7. [Plantillas](#7-plantillas)
8. [Proyecto de referencia: reductor de velocidad](#8-proyecto-de-referencia-reductor-de-velocidad)

## 1. Tablero de progreso

Solo el orquestador edita esta sección. Es la fuente de verdad para retomar el trabajo en otra sesión.

| Estado | Significado |
|---|---|
| ⬜ Pendiente | Disponible para planificación |
| 🟡 En desarrollo | Agente trabajando |
| 🔵 En revisión | Esperando integración |
| 🟣 En pruebas | QA validando |
| 🔴 Bloqueado | Error o dependencia pendiente |
| 🟢 Completado | Integrado y verificado |

### Fase 27

| Tarea | Entrega | Responsable | Estado | Rama y commit | Notas |
|---|---|---|---|---|---|
| 27.01 Reproducir el fallo de referencias | E1 | QA | 🟢 | `fase27/27.01-regresion` | `c213487`: 83 ediciones. En la versión 7 fallaban 55 de las primeras 75, 50 de ellas sin avisar |
| 27.02 Seguimiento de caras y aristas | E1 | A | 🟢 | `fase27/27.02-historial` | `271a4e4`: motor 2/2 y suite completa. Ninguna cara sin origen conocido |
| 27.03 Referencias persistentes y migración | E1 | B | 🟢 | `fase27/27.03-referencias` | `8121f73`: suite completa aprobada con datos simulados. Sin conectar hasta 27.04 |
| 27.04 Integración en las operaciones | E1 | A, B | 🟢 | `fase27/27.04-motor`, `fase27/27.04-documento` | `72a490e`: 75 de 75 ediciones y suite completa con Codex |
| 27.05 Diagnóstico y reparación | E1 | K, B | 🟢 | `fase27/27.05-calculo`, `fase27/27.05-interfaz` | `27b937a`. QA aprobó E1 con 647 ediciones al azar sin cambios silenciosos |
| 27.06 Grafo de dependencias | E2 | B | 🟢 | `fase27/27.06-grafo` | `6d387c0`: 604 ediciones sin omitir ningún paso afectado. Unos 1 ms con 512 pasos |
| 27.07 Regeneración incremental | E2 | M, A | 🟢 | `fase27/27.07-incremental`, `fase27/27.07-motor` | `77bf810`: editar el último de 100 pasos encadenados baja de 1,68 s a 0,20 s y solo rehace ese paso. QA aprobó la entrega en `16fdeb7` |
| 27.08 Suprimir, reactivar y reordenar | E3 | B, K | 🟣 | `main` | `f0e6160`. Prueba en `tests/HistoryChecks.swift`. Aprobada en lo automatizado en `ea9e876` |
| 27.09 Variables y ecuaciones | E3 | B, K | 🟣 | `main` | `f0e6160`. Prueba en `tests/EquationChecks.swift`. Aprobada en lo automatizado en `ea9e876` |
| 27.10 Configuraciones de piezas | E4 | B, K | 🟣 | `main` | `f0e6160`. Prueba en `tests/ConfigurationChecks.swift`. Aprobada en lo automatizado en `ea9e876` |
| 27.11 Asistente y MCP | E4 | L | 🟣 | `main` | `f0e6160`. Pruebas en `tests/ChatChecks.swift` y `tests/mcp_stdio.py`. Aprobada en lo automatizado en `ea9e876` |
| 27.12 Validación completa | E4 | QA | 🟣 | `fase28/28.25-validacion` | `ea9e876`, junto con 28.28. Faltan las pruebas manuales |

### Fases posteriores

| Fase | Agentes principales | Depende de | Estado |
|---|---|---|---|
| 28 Sketcher profesional | C, K, B | 27-E1 | 🟡 [Plan](README-FASE-28.md) |
| 29 Modelado avanzado de sólidos | A, D, K | 27-E1. Las curvas 3D requieren validar 28.25 | 🟡 [Implementada; faltan pruebas a mano](README-FASE-29.md) |
| 30 Ensamblajes profesionales | E, B, M | 27-E2 | ⬜ |
| 31 Planos de fabricación | F, K, B | 27-E1. La lista de materiales espera a la 30 | ⬜ |
| 32 Interoperabilidad CAD | G, A, E | La jerarquía STEP espera a la 30 | ⬜ |
| 33 Superficies profesionales | H, A, K | 27-E1 y splines de la 28 | ⬜ |
| 34 Simulación estructural 3D | I, A, K | 27-E1 | ⬜ |
| 35 Manufactura y CAM | J, A, K | 27-E1. Las soldaduras esperan a la 30 | ⬜ |

### Registro de sesiones

Añade una fila al terminar cada sesión, también si se interrumpe.

| Fecha | Commit de partida | Integrado | Pruebas | Siguiente paso o bloqueo |
|---|---|---|---|---|
| 27/12/2026 | `db3bc86` | Contrato de referencias | Base aprobada: motor 2/2, app, MCP y Codex, firma | Turno 1: 27.01, 27.02 y 27.03 |
| 27/12/2026 | `fb8cf1b` | 27.02 y 27.03 | Suite completa con Codex, código 0. `checkMetalSheet` necesita la pantalla desbloqueada | Turno 2: 27.04. 27.01 se une con ella |
| 28/12/2026 | `0e066bd` | 27.01 y 27.04 | Suite completa con Codex, código 0, 75 ediciones | Turno 3: 27.05 y validación de E1 |
| 28/12/2026 | `7280bd9` | 27.05 y **entrega E1**, aprobada por QA | 83 ediciones, 47 documentos anteriores, chat y MCP. Faltan el recorrido con ratón y VoiceOver, y abrir los archivos en otra aplicación | Turno 4: 27.06 y línea base de 27.07 |
| 28/12/2026 | `f0f5b41` | 27.06, 27.07 y corrección del vaciado, ya publicada en `main` (`4d75476`) | Motor 2/2 y suite de cada rama. Una cadena de 512 pasos no cabe entera en el límite: editar el último tarda 8,6 s y el pico llega a 1063 MiB | Validación de E2 |
| 28/12/2026 | `e3154bb` | QA rechazó E2: un canto podía alterar un cuerpo guardado, y al renombrar un paso detenido los avisos conservaban el nombre anterior. Corregidos en `18d6050` | Motor 2/2, 5 series largas nuevas y batería de la app sin la captura de ventana, que necesita la pantalla desbloqueada | Segunda validación de E2 |
| 28/12/2026 | `ab18e79` | Documentos de `870d43e` y pruebas de `2e3b63c` en `ca0d227` | AppKit recolocó la hoja fuera de lugar en el primer intento. Detrás del escritorio se detectó la vista vacía y se capturó dos veces la superficie real | Repetir QA y batería completa, pedir autorización antes de publicar |
| 28/12/2026 | `16fdeb7` | **27-E2 aprobada por QA** y publicada. La fila estaba solo en la rama `integracion/27-E3` | Motor 2/2, 4830 casos sin alterar entradas y 3 series de 120 ediciones sin diferencias | 27.08 y 27.09 |
| 31/12/2026 | `f0e6160` | 27.08 a 27.11, con otra implementación que la de `integracion/27-E3`. Esa rama se conserva y no se fusiona | Suite completa sin Codex como línea base de la fase 28 | 27.12 pendiente. La fase 28 se registra en [su plan](README-FASE-28.md#registro-de-sesiones) |
| 01/01/2027 | `5712855` | Validación de 27.12, 28.25 y 28.28. La suite de `main` no pasaba: una prueba de la 28.26 era imposible y otra, la de Metal, estaba desactivada. La app no cambió | Motor, 52 comprobaciones con MCP, Codex y Metal, firma y marcos | En `main` local, sin publicar. Faltan las pruebas manuales |

## 2. Agentes y turnos

```text
                    ORQUESTADOR
                         │
        ┌────────────────┼────────────────┐
        │                │                │
    Desarrollo       Desarrollo       Agente QA
     Agente A         Agente B       Independiente
        │                │                │
        └────────────────┼────────────────┘
                         │
                Integración y revisión
                         │
                  Pruebas completas
                         │
                  Siguiente entrega
```

| Agente | Especialidad | Responsabilidad | Archivos principales |
|---|---|---|---|
| ORQ | Orquestador | Planificación, contratos, dependencias e integración | Los [compartidos](#archivos-compartidos) |
| A | Geometría C++ | Open CASCADE y operaciones geométricas | `engine/src/` |
| B | Motor paramétrico | Historial, referencias y dependencias | `app/Model.swift`, `app/LinkedCopies.swift` |
| C | Sketcher | Bocetos y restricciones | `app/PolygonSketch.swift`, `app/ConstraintSolver.swift` |
| D | Modelado | Operaciones avanzadas de sólidos | `engine/src/profiles.cpp`, `app/OperationBuilder.swift` |
| E | Ensamblajes | Componentes, relaciones y movimiento | `app/Components.swift`, `app/Kinematics.swift` |
| F | Documentación técnica | Planos, cotas y tolerancias | `app/Drawing.swift`, `engine/src/drawing.cpp` |
| G | Interoperabilidad | STEP, IGES, DXF y otros formatos | `engine/src/io.cpp` |
| H | Superficies | NURBS y modelado de superficies | `engine/src/surfaces.cpp`, `app/SurfacePreview.swift` |
| I | Ingeniería | Simulación y elementos finitos | `app/BarAnalysis.swift`, `app/Engineering.swift` |
| J | Manufactura | Chapa, CAM y mecanizado | `app/Toolpath.swift`, `app/Engineering.swift` |
| K | Interfaz | SwiftUI, Metal y experiencia de uso | `app/Otriform.swift` (con ORQ), `app/Viewport.swift` |
| L | Inteligencia artificial | Asistente, contratos y MCP | `app/OperationCatalog.swift`, `app/ChatDesign.swift`, `mcp/` |
| M | Rendimiento | Memoria, regeneración y visor | Los que indique cada medición |
| QA | Calidad | Pruebas independientes y regresiones | `tests/`, `engine/tests/` |

Son roles, no sesiones permanentes. Con cuatro agentes simultáneos, reserva **uno para ORQ, dos para desarrollo y uno para QA**. El resto espera en cola. Con menos capacidad, ORQ trabaja por turnos, pero quien implementa una función nunca la valida como QA.

### Archivos compartidos

Solo ORQ los modifica, o el agente al que ORQ ceda el turno por escrito en su encargo.

| Archivo | Por qué |
|---|---|
| `engine/include/otriform.h`, `engine/src/internal.hpp`, `engine/CMakeLists.txt` | Contrato entre el motor y la app. Cada fuente C++ nueva se registra en CMake |
| `app/Model.swift` | Formato del documento, evaluación e historial |
| `app/Otriform.swift`, `app/Automation.swift` | Menús, inspector, estado de la app y propuestas |
| `app/OperationCatalog.swift` | Lo compilan la app y el helper MCP: `mcp/` contiene un enlace simbólico |
| `scripts/build-app.sh` | Lista de bibliotecas. Los `.swift` de `app/` y `tests/` se compilan solos |
| `README.md` y este documento | Estado del proyecto |

## 3. Protocolo del orquestador

### Límites

- **No publiques.** Invocar al orquestador autoriza ramas, carpetas de trabajo y commits locales. Subir a GitHub, abrir PR o borrar ramas requiere que el usuario lo pida.
- **No pierdas trabajo ajeno.** Conserva los cambios locales y las carpetas y ramas que no creaste, incluidas las `Foxium-A` a `Foxium-G` que muestra `git worktree list`.
- **No cierres la app del usuario.** Compilar en la raíz sustituye `build/Otriform.app`. Usa las carpetas de trabajo mientras la tenga abierta.
- **No uses cuentas personales.** Las pruebas de ChatGPT y Claude emplean programas simulados. No leas `~/.codex` ni las credenciales de Claude.
- **Commits en español**, sin coautoría ni mención de herramientas de IA.

### Al iniciar

1. Lee este documento, `README.md` y las instrucciones del repositorio.
2. Comprueba el estado:

   ```sh
   git status --short --untracked-files=all
   git log --oneline -5
   git worktree list
   ```

3. Si hay cambios sin registrar, enséñaselos al usuario y pregúntale si forman parte de la base. **Una carpeta de trabajo nueva no los recibe.** No los descartes ni los guardes en un *stash*.
4. Ejecuta las [pruebas completas](#comandos) sobre el commit de partida y anótalo en el registro. Si algo falla antes de empezar, conserva el comando y el error para distinguirlo de una regresión.
5. Elige la primera tarea ⬜ cuyas dependencias estén 🟢.

### Por cada entrega

1. **Fija los contratos.** Escribe y registra las firmas compartidas antes de delegar.
2. **Crea una carpeta por agente**, fuera de carpetas sincronizadas con iCloud:

   ```sh
   base=$(git rev-parse --verify HEAD)
   mkdir -p ~/Otriform-trabajo
   git worktree add -b fase27/27.02-historial ~/Otriform-trabajo/27.02 "$base"
   ```

3. **Delega** con la [plantilla del especialista](#encargo-para-un-especialista) y el encargo de la tarea.
4. **Supervisa.** Si dos agentes necesitan el mismo archivo compartido, decide el orden. Si un contrato debe cambiar, detén a los afectados, cámbialo tú y avísales.
5. **Revisa una entrega a la vez**: el diff completo, los archivos nuevos y el informe. Devuélvela si toca archivos que no le corresponden.
6. **Une primero en una rama de integración**, por ejemplo `integracion/27-E1`, y pide a QA que valide ese commit exacto.
7. **Pasa a `main` local solo con el informe de QA aprobado.** Si QA la devuelve, vuelve a 🟡 con el fallo anotado.
8. **Actualiza** el tablero, el registro y la tabla de fases de `README.md`. Continúa con la siguiente tarea disponible.

### Cuándo parar y preguntar al usuario

- Hay cambios locales que no sabes si forman parte de la base.
- Una decisión rompería la lectura de documentos existentes.
- Hace falta una dependencia nueva, una licencia o un servicio de pago.
- Una entrega falla dos veces en QA por la misma causa.

## 4. Fase 27 · Motor paramétrico profesional

**Objetivo.** Poder editar cualquier paso anterior de una pieza sin que los pasos siguientes cambien de sitio en silencio.

### El fallo que abre la fase

Otriform guarda las caras y aristas **por su número** dentro del cuerpo de entrada: `Detail.face` y `Detail.edge`, `Operation.press` y `SketchSupport.face`. Open CASCADE vuelve a numerarlas en cada cálculo. Si una edición anterior cambia el orden, el número apunta a otra parte y la operación se aplica allí sin error.

Reproducido el 27 de diciembre de 2026 con OCCT 8.0.2:

1. Caja de 60 × 40 × 10 mm.
2. Caja de 20 × 10 × 20 mm, movida a X 20, Y 15, Z 5, y restada de la primera. Queda un bolsillo cerrado.
3. Redondeo de 2 mm en la arista vertical de la esquina (60, 40), que es la **número 15**.
4. Edita el movimiento del paso 2 a **Y −5**. El bolsillo pasa a abrirse al borde.

| | Arista 15 | Volumen antes del redondeo | Volumen después |
|---|---|---|---|
| Original, Y 15 | (60, 40, 0) a (60, 40, 10) | 23 000 mm³ | 22 991,416 mm³ |
| Editado, Y −5 | **(20, 5, 10) a (40, 5, 10)** | 23 500 mm³ | **23 482,832 mm³** |
| Resultado correcto | (60, 40, 0) a (60, 40, 10), ahora la número 18 | 23 500 mm³ | **23 491,416 mm³** |

El redondeo salta de la esquina al borde del bolsillo. La esquina quita `(4 − π) · 10 ≈ 8,584 mm³` y el borde equivocado quita el doble.

Afecta a redondeos, chaflanes, vaciados, extrusión de caras y bocetos sobre caras, y también a las copias enlazadas y a las propuestas del asistente y de MCP, que usan los mismos números.

### Reglas de la fase

- **Ante la duda, detenerse.** Si una referencia no identifica una sola cara o arista, la operación se detiene y pide reparación. Nunca se elige la más parecida sin avisar.
- **Lo que no depende del fallo se sigue viendo.** Hoy un error en un paso impide abrir el documento, porque `Kernel.evaluate` lo rechaza entero. Una referencia perdida debe detener solo esa operación y las que dependen de ella.
- **Los documentos de versión 7 y anteriores se abren.** Sus números se resuelven sobre la geometría original, antes de permitir ninguna edición. El archivo no cambia hasta que el usuario guarda.
- **Regenerar es determinista.** El mismo documento da las mismas referencias en cada apertura.

### Contrato vigente entre A y B

Registrado el 27 de diciembre de 2026 en `engine/include/otriform.h` y `app/TopologyReference.swift`. Solo ORQ lo cambia.

**Motor (A).** Cada función que devuelve un `FXShape` guarda en él la procedencia de sus caras. `fx_origins` y `fx_edge_topology` la consultan. Las firmas existentes no cambian.

- Una cara conservada, recortada, movida o reflejada es `FX_KEPT`. Las que salen de otras son `FX_GENERATED`, con una fila por cada cara de origen: las dos que comparten la arista de un redondeo, o la exterior de una pared vaciada. Las demás son `FX_NEW`, con un papel que no depende de las medidas.
- Una cara fusionada tiene una fila por cada origen. Una cara de entrada sin filas ha desaparecido.

**Documento (B).** Con esas filas asigna nombres en cada evaluación:

- **Una cara conservada mantiene su nombre**, también en copias y reflejos. Así las piezas repetidas siguen compartiendo referencias.
- **Lo que llega como herramienta o repetición** recibe un nombre nuevo, derivado del paso que lo combina, del índice de la repetición y del nombre anterior. Así una pieza unida a su propia copia no tiene nombres repetidos.
- **Una cara dividida** da el mismo nombre a sus partes. Deciden las vecinas guardadas en la referencia. Si la referencia se creó con varias partes y ahora queda una sola, esta solo vale si coinciden las vecinas: puede ser la otra parte.
- `Detail`, `press` y `SketchSupport` conservan su número y ganan una referencia opcional. **Si hay referencia, manda ella.** Sin referencia, el número solo vale para la revisión en la que se eligió y se convierte al aplicar el paso o al migrar un documento anterior.

Añadido al revisar 27.03, para 27.04:

- **Caras y aristas gemelas.** Los nombres no distinguen, por ejemplo, los dos bordes de un taladro que cruza un cilindro. La referencia gana `twin: Twin?`, con el número elegido y un resumen de los nombres y de `FXEdgeTopology` de todo el cuerpo. Solo se guarda si hace falta, y solo vale mientras ese resumen no cambie. Si cambia, es `ambiguous`.
- **Los lados y huecos de un perfil no se identifican por su posición.** `SketchVertex` y los huecos ganan un `id` estable y opcional, que se asigna al aplicar o migrar. `Kernel.evaluate` traduce el papel de `FX_NEW` a ese `id` antes de nombrar. Así, insertar o borrar un punto no convierte un lado en otro. Vale para todas las operaciones con perfil o trayectoria.
- **En un taladro rectangular** el índice de repetición es `64 * fila + columna`, en la orientación original de la pieza.
- **Reemplazar un cuerpo por otro no toca los nombres.** `Operation.replacing` cambia cuerpos, nunca `FaceName.step`.
- **Una propuesta con varias operaciones** fija los números de cuerpos existentes con la revisión mostrada, antes de aplicar sus cambios.
- Una arista degenerada lleva la misma cara dos veces, como una costura. Ninguna fila de `FXEdgeTopology` tiene una cara 0.
- **El resumen de `twin` conserva el orden de las filas y de los vértices de cada arista.** Al girar un cilindro 180° solo cambia ese orden, y sin él se elegiría el otro borde.
- **El resumen de `twin` incluye también la orientación**: eje y ángulo de los giros, y planos de simetrías, bocetos y taladros anteriores. Al cambiarla, OCCT puede intercambiar dos bordes gemelos sin que cambie nada más. Las medidas y los desplazamientos no cuentan.
- **Los `id` que se asignan al migrar se derivan del documento**, no son aleatorios. Dos aperturas guardan los mismos bytes.
- **`openings` conserva su tipo**, con los `id` en una lista paralela opcional. Al recibir una lista nueva, un hueco igual a uno anterior conserva su `id`. Si la cantidad no cambia, los demás lo conservan por posición. El resto recibe uno nuevo.
- **Un lado se identifica por el punto donde empieza.** Borrar ese punto pierde el lado. Borrar el punto donde termina lo conserva.
- **Los índices de `FX_NEW` cuentan los puntos que recibe el motor.** Si Swift añade puntos al redondear una esquina, traduce desde esa lista ampliada. En la transición, el papel es `100 + 128 * i + j`.
- **La numeración de caras debe repetirse entre ejecuciones.** Hoy varía al vaciar algunos cuerpos con chaflanes curvos. A lo corrige en 27.04 sin cambiar los números de los demás resultados.
- Si al migrar no se puede crear una referencia, el documento se abre igual y conserva el número solo para esa revisión.

Para 27.05, entre B (cálculo) y K (interfaz):

- `Kernel.regenerate` devuelve `stops: [UUID: StepStop]`, y `Workspace.stops` los publica. K solo los lee.
- **Se detienen solo los pasos con una referencia perdida o ambigua, y los que dependen de ellos.** Los demás errores siguen rechazando la edición.
- El cuerpo de entrada de un paso detenido sigue visible, para elegir en él la nueva cara o arista.
- Una edición que detiene pasos posteriores **se aplica** y se puede deshacer. Se rechaza si el que se detiene es el paso editado o uno nuevo.
- Una propuesta del asistente o de MCP que detenga pasos que antes funcionaban se rechaza con el motivo.
- Reparar es aplicar el mismo paso con el número nuevo y sin referencia. No hay un formato de archivo nuevo: al abrir se vuelve a calcular qué está detenido.

Para 27.07, entre A (motor) y M (cálculo):

- **Una operación del motor no modifica sus entradas**, tampoco si falla. Así un cuerpo reutilizado da lo mismo que uno recién calculado.
- **Se guarda solo el último cálculo completado**, dentro de `Kernel.queue` y con un límite de 256 MiB. `Project.affected(since:)` decide qué se recalcula. Las comprobaciones de todo el proyecto se repiten siempre.
- **Exportar y crear planos usan el cálculo completo.**

| Pieza | Propietario |
|---|---|
| `FXOrigin`, `FXEdgeTopology` | A |
| `FaceName`, `FaceReference`, `EdgeReference` y su resolución | B |
| `Resolution`: `found`, `lost`, `ambiguous`. Solo la primera permite continuar | B |

Datos del código actual que condicionan el diseño:

- Las caras se numeran con `TopExp_Explorer` y las aristas con `TopExp::MapShapes`. Son dos recorridos distintos, y la malla que selecciona el usuario usa los mismos números.
- `BRepTools_History` y los métodos `Modified`, `Generated` e `IsDeleted` de los algoritmos de OCCT aportan el historial. `fx_fuse` y `fx_common` llaman a `SimplifyResult`, que une caras: esa parte también debe quedar registrada.
- `fx_shell` combina varias operaciones y tiene dos métodos, uno exacto para cuerpos planos convexos y otro por desfase. Hay que encadenar sus historiales.
- `.pattern` y `.drill` repiten operaciones dentro de un solo paso.
- Un STEP importado no tiene historial. Sus caras se nombran al importar y después se conservan.

### Orden de trabajo

| Turno | Desarrollo 1 | Desarrollo 2 | QA |
|---|---|---|---|
| 1 | A · 27.02 | B · 27.03 | 27.01 |
| 2 | A · 27.04 motor | B · 27.04 documento | Casos de migración |
| 3 | K · 27.05 interfaz | B · 27.05 evaluación parcial | **Validar E1** |
| 4 | B · 27.06 | M · línea base de 27.07 | Casos de dependencias |
| 5 | M · 27.07 | K · diseño de 27.08 | **Validar E2** |
| 6 | B · 27.08 y después 27.09 | K · 27.08 y después 27.09 | **Validar E3** |
| 7 | B, K · 27.10 | L · 27.11 | 27.12 y **validar E4** |

### Encargos listos para delegar

Pega primero la [plantilla del especialista](#encargo-para-un-especialista) y después el bloque de la tarea.

#### 27.01 · Reproducir el fallo de referencias

> **Agente QA. Depende de:** base actual.
> Añade a `tests/` una prueba con el caso de «El fallo que abre la fase» y verifica que hoy falla: debe esperar 23 491,416 mm³ con tolerancia de 0,01 y obtiene 23 482,832. Busca casos equivalentes en chaflán, vaciado, extrusión de cara y boceto sobre cara, incluidos uno en el que la cara desaparece y otro en el que se divide en dos. Guarda documentos de versión 7 de cada caso en `tests/` para probar la migración. No corrijas nada en `app/` ni en `engine/`.
> **Entrega:** pruebas que fallan por la causa esperada, en una rama que ORQ unirá junto con 27.04 para no dejar `main` en rojo.

#### 27.02 · Seguimiento de caras y aristas en OCCT

> **Agente A. Depende de:** base actual y contrato registrado.
> Haz que las operaciones de `engine/src/` que reciben o producen un cuerpo puedan devolver el historial de caras del contrato. Conserva las funciones actuales de la API C. Cubre primitivas, extrusión, revolución, transición, barrido, booleanas, perforaciones, relieve, extrusión de cara, redondeo, chaflán, vaciado, transformación y simetría. Define quién libera la memoria.
> **Aceptación:** en cada operación, cada cara del resultado tiene una procedencia o consta como nueva, y cada cara de entrada consta como conservada, modificada o eliminada. Comprueba una unión que fusiona caras coplanares, un corte que divide una cara y un corte que elimina otra. Pruebas en `engine/tests/`.

#### 27.03 · Referencias persistentes y compatibilidad

> **Agente B. Depende de:** contrato acordado con A. Usa datos simulados hasta integrar 27.02.
> Crea el nombre persistente de caras y aristas y su resolución en un archivo Swift nuevo. Sube la versión del documento a 8 y añade la migración desde la 7 y anteriores: resuelve cada número sobre la geometría original antes de cualquier edición. Comprueba también que una versión anterior rechaza el documento nuevo con un mensaje claro.
> **Aceptación:** ida y vuelta JSON sin pérdidas, `examples/Transmision.otriform` y los documentos de 27.01 dan el mismo volumen antes y después de migrar, y la resolución distingue una, ninguna y varias coincidencias.

#### 27.04 · Integración en las operaciones

> **Agentes A y B. Depende de:** 27.02 y 27.03. B tiene el turno de `app/Model.swift`.
> Sustituye los números guardados en `Detail`, `Operation.press` y `SketchSupport` por referencias persistentes. Las selecciones del visor, las propuestas del asistente y las de MCP siguen llegando como números de la revisión actual: conviértelas en referencias al aplicarlas. Adapta `app/LinkedCopies.swift` para que un paso repetido en una copia apunte a la cara equivalente.
> **Aceptación:** pasan las pruebas de 27.01. Los casos ambiguos y perdidos se detienen con un error que nombra el paso. Las piezas sin cambios de topología dan los mismos volúmenes que antes.

#### 27.05 · Diagnóstico y recuperación

> **Agentes K y B. Depende de:** 27.04.
> B hace que una referencia perdida detenga ese paso y los que dependen de él, y que el resto de la pieza se calcule y se vea. K marca el paso en **Historial**, explica en una frase qué se perdió y permite elegir la nueva cara o arista en el visor, con vista previa antes de aplicar. Ofrece también editar o eliminar el paso.
> **Aceptación:** abrir, reparar, guardar y reabrir un documento con una referencia perdida. Deshacer devuelve el estado anterior a la reparación. Cancelar no cambia nada. No se puede exportar una pieza con pasos detenidos sin un aviso claro. Controles accesibles con teclado y VoiceOver.

#### 27.06 · Grafo de dependencias

> **Agente B. Depende de:** 27.04.
> Deriva de `Operation.inputs` y de las referencias qué pasos dependen de cada uno. Calcula los afectados por una edición y detecta ciclos y entradas ausentes. No guardes el grafo en el documento: se obtiene de los pasos.
> **Aceptación:** pruebas con cadenas, ramas independientes, copias enlazadas, articulaciones y bocetos sobre caras. Un ciclo se rechaza nombrando los pasos implicados.

#### 27.07 · Regeneración incremental

> **Agente M. Depende de:** 27.06.
> Hoy `Kernel.evaluate` recalcula el historial entero en cada cambio. Mide primero el tiempo y la memoria con piezas de 10, 100 y 512 pasos. Después reutiliza los resultados que no dependen del cambio, dentro de `Kernel.queue` y con un límite de memoria.
> **Aceptación:** al editar el último de 100 pasos encadenados solo se recalcula ese paso. Para una serie de ediciones, deshacer y rehacer, el resultado incremental coincide con el cálculo completo en caras, volumen y referencias. El informe incluye las cifras antes y después, el equipo y el comando.

#### 27.08 · Suprimir, reactivar y reordenar

> **Agentes B y K. Depende de:** 27.06 y 27.07.
> Permite suprimir un paso sin borrarlo, reactivarlo y moverlo en **Historial**. Al suprimir, indica qué pasos dependientes quedan suprimidos y pide confirmación si hay alguno. Impide colocar un paso antes de algo que necesita y explica por qué.
> **Aceptación:** suprimir y reactivar devuelve la misma geometría y las mismas referencias. Todo se deshace en un solo `⌘Z` y se conserva al reabrir.

#### 27.09 · Variables globales y ecuaciones

> **Agentes B y K. Depende de:** 27.06.
> Añade variables con nombre y permite escribir expresiones en las medidas. Admite `+ − × ÷`, paréntesis, unidades mm y grados, y funciones básicas. Escribe un analizador propio y acotado: no uses `NSExpression` ni ejecutes código del documento. Acepta coma y punto decimal.
> **Aceptación:** con `ancho = 60` y `largo = ancho / 1,5`, el largo es 40 y cambia a 60 cuando `ancho` pasa a 90. Se rechazan ciclos, nombres repetidos, división por cero, unidades incompatibles y resultados no finitos, sin perder el último estado válido.

#### 27.10 · Configuraciones de piezas

> **Agentes B y K. Depende de:** 27.09.
> Permite guardar varias versiones de una pieza en el mismo documento, con valores de variables y pasos suprimidos distintos, y cambiar entre ellas.
> **Aceptación:** una placa con configuraciones de 60 y 90 mm conserva referencias, material y nombre al alternar. Exportar usa la activa e indica cuál es. Eliminar la activa exige elegir otra.

#### 27.11 · Asistente y MCP

> **Agente L. Depende de:** contratos de 27.04, 27.08, 27.09 y 27.10 estabilizados.
> Expón en `app/OperationCatalog.swift` las variables, la supresión y las configuraciones, y comunica las referencias perdidas en el contexto. El modelo nunca elige por su cuenta una referencia ambigua: pregunta al usuario. Conserva la vista previa y la aprobación. Actualiza `app/ChatDesign.swift` y recompila el helper.
> **Aceptación:** cada operación nueva pasa por la prueba del esquema en `tests/ChatChecks.swift` y por la del helper. Las propuestas que usan números de una revisión anterior se rechazan.

#### 27.12 · Validación completa

> **Agente QA. Depende de:** todas las entregas de la fase.
> Ejecuta las pruebas completas y las manuales de la sección 6. Recorre además un documento de versión 7 creado antes de la fase: abrir, editar un paso anterior, reparar, usar variables, cambiar de configuración, guardar y reabrir. Intenta romper la función con historiales largos, importaciones STEP y ediciones repetidas.
> **Entrega:** informe con cada criterio aprobado, fallido u omitido. No corrijas el código.

### Aceptación de la fase

- El caso de partida da 23 491,416 mm³ y ninguna prueba encuentra un cambio silencioso de cara o arista.
- Los documentos de versiones 1 a 7 disponibles se abren con el mismo resultado que antes de la fase.
- Una referencia ambigua o perdida siempre se puede reparar desde la interfaz.
- La regeneración incremental equivale a la completa y las mediciones están registradas.

## 5. Fases 28 a 35

Cada bloque se puede entregar por separado. Antes de comenzar una fase, ORQ convierte sus bloques en tareas numeradas con encargos como los de la 27 y las añade al tablero. ORQ y QA participan en todas. Los valores de aceptación son casos mínimos con solución conocida, no la prueba completa.

### Fase 28 · Sketcher profesional

- **Objetivo.** Bocetos definidos por completo mediante cotas y restricciones que se resuelven a la vez.
- **Agentes.** C, K, B. **Depende de** 27-E1.
- **Punto de partida.** `app/ConstraintSolver.swift` calcula grados de libertad locales en perfiles rectos. Los arcos y las reglas relativas quedan fuera.

| Bloque | Tareas | Responsable |
|---|---|---|
| 28.1 | Solución simultánea con puntos, rectas, círculos y arcos | C |
| 28.2 | Geometría de construcción, contornos interiores y varios contornos | C, K |
| 28.3 | Proyección de aristas y caras existentes con referencias de la fase 27 | B, C |
| 28.4 | Splines y continuidad con los tramos vecinos | C |
| 28.5 | Bocetos y trayectorias 3D | C, K |

**Entregables.** Solucionador, editor, migración de los bocetos actuales y guía de restricciones.

**Aceptación.** Un rectángulo con esquinas compartidas pasa de 8 grados de libertad a 4 con dos reglas horizontales y dos verticales, a 2 al fijar una esquina y a 0 con dos cotas. Una quinta regla redundante no baja de 0. Las restricciones incompatibles se identifican y se conserva el último estado válido. Una arista proyectada sigue a su original al editarla.

### Fase 29 · Modelado avanzado de sólidos

[Plan de integración multiagente de la fase 29](README-FASE-29.md) · Tablero de tareas, turnos, contratos y pruebas de aceptación.

- **Objetivo.** Las operaciones habituales de una pieza de plástico o mecanizada.
- **Agentes.** A, D, K. **Depende de** 27-E1; los barridos por curvas 3D, de 28.5.

| Bloque | Tareas | Responsable |
|---|---|---|
| 29.1 | Redondeo de radio variable y chaflán asimétrico | A |
| 29.2 | Ángulo de desmoldeo | A |
| 29.3 | Nervaduras y refuerzos | D |
| 29.4 | Patrones de operaciones: lineal, circular, por curva y simetría | D |
| 29.5 | Barrido de sección libre y transición con varias secciones y guías | A, D |

**Entregables.** Funciones del motor con historial de caras, inspector con vista previa y operaciones en el catálogo.

**Aceptación.** Una caja de 60 × 40 × 10 mm con desmoldeo de 3° hacia dentro desde la base tiene una cara superior de 58,952 × 38,952 mm y 23 479,58 mm³. Un redondeo variable de 2 a 5 mm mide esos radios en sus extremos. Los radios y ángulos imposibles se rechazan sin alterar la pieza.

### Fase 30 · Ensamblajes profesionales

- **Objetivo.** Montajes de 50 a 100 componentes que se mueven y avisan de colisiones.
- **Agentes.** E, B, M. **Depende de** 27-E2.
- **Punto de partida.** Hay árbol de componentes, copias enlazadas, articulaciones simples y medición de interferencias, todo en un solo documento.

| Bloque | Tareas | Responsable |
|---|---|---|
| 30.1 | Piezas en documentos enlazados y subensamblajes | B, E |
| 30.2 | Restricciones de montaje: coincidente, concéntrica, distancia y ángulo | E |
| 30.3 | Movimiento con límites y transmisión entre piezas | E |
| 30.4 | Interferencias estáticas y durante el movimiento | E, M |
| 30.5 | Carga y visualización de montajes grandes | M |

**Entregables.** Formato de enlace con rutas relativas, solucionador de montaje e informe de interferencias.

**Aceptación.** Un eje libre tiene 6 grados de libertad. Concéntrico a un agujero queda en 2, y con una cara coincidente, en 1. Dos cubos de 10 mm solapados 2 mm en un eje dan 200 mm³ de interferencia. Un documento enlazado ausente se puede localizar y no impide abrir el montaje.

### Fase 31 · Planos de fabricación

- **Objetivo.** Planos que se actualizan con la pieza y sirven para fabricarla.
- **Agentes.** F, K, B. **Depende de** 27-E1; la lista de materiales, de 30.1.
- **Punto de partida.** Tres proyecciones, sección XZ, cotas exteriores, PDF y DXF. La hoja no se guarda en el documento.

| Bloque | Tareas | Responsable |
|---|---|---|
| 31.1 | Hojas guardadas y vistas, secciones y detalles asociativos | F, B |
| 31.2 | Cotas asociativas con tolerancia individual y ajustes ISO | F |
| 31.3 | Tolerancias geométricas, referencias y acabados superficiales | F |
| 31.4 | Cajetín editable, lista de materiales y globos | F, K |
| 31.5 | Revisiones | B, K |

**Entregables.** Documento de plano, editor de hoja y exportación PDF y DXF.

**Aceptación.** Al cambiar el ancho de 60 a 80 mm, la cota asociada muestra 80. Si su arista desaparece, la cota queda marcada y no muestra un valor antiguo. Tres copias de una pieza aparecen en una fila con cantidad 3. El PDF impreso al 100 % conserva la escala.

### Fase 32 · Interoperabilidad CAD

- **Objetivo.** Intercambiar piezas y montajes sin perder estructura.
- **Agentes.** G, A, E. **Depende de** 30.1 para la jerarquía.
- **Punto de partida.** Importa un STEP de un solo sólido y exporta STEP, STL y DXF.

| Bloque | Tareas | Responsable |
|---|---|---|
| 32.1 | STEP con varios sólidos, nombres y colores | G |
| 32.2 | Jerarquía de componentes en STEP | G, E |
| 32.3 | Importación DXF como boceto y capas en la exportación | G |
| 32.4 | IGES, con reparación de superficies | G, A |
| 32.5 | Evaluación de traductores propietarios: formatos, coste y licencia. Solo informe | G |

**Entregables.** Importadores con informe de lo que no se pudo leer, y archivos de referencia con licencia que permita incluirlos.

**Aceptación.** Un montaje con dos niveles, nombres y colores vuelve igual tras exportar e importar, con una diferencia de volumen relativa menor de 10⁻⁶. Los archivos dañados, vacíos o en pulgadas se tratan de forma explícita. Al menos un archivo se comprueba en otra aplicación CAD.

### Fase 33 · Superficies profesionales

- **Objetivo.** Crear y unir superficies hasta obtener un sólido.
- **Agentes.** H, A, K. **Depende de** 27-E1 y 28.4.
- **Punto de partida.** Una superficie B-spline solo en vista previa, que no se guarda.

| Bloque | Tareas | Responsable |
|---|---|---|
| 33.1 | Superficies guardadas en el documento, con pesos editables | H |
| 33.2 | Superficies por contorno, barrido y desfase | H, A |
| 33.3 | Recortar, extender, unir y convertir en sólido | A |
| 33.4 | Continuidad de posición, tangencia y curvatura | H |
| 33.5 | Mapa de curvatura y líneas de cebra | K |

**Entregables.** Operaciones con historial de caras y herramientas de análisis en el visor.

**Aceptación.** Una esfera de 25 mm de radio muestra curvatura gaussiana de 0,0016 mm⁻² y un plano, 0. Seis caras cuadradas unidas forman un cubo cerrado con el volumen exacto. Una superficie abierta nunca aparece como sólido, ni con masa ni como imprimible.

### Fase 34 · Simulación estructural 3D

- **Objetivo.** Estimar tensiones y deformaciones elásticas con un error conocido.
- **Agentes.** I, A, K. **Depende de** 27-E1, para que cargas y apoyos conserven su cara.
- **Punto de partida.** Barras axiales 1D con referencia analítica y materiales con módulo de Young. Falta el coeficiente de Poisson.

| Bloque | Tareas | Responsable |
|---|---|---|
| 34.1 | Elección del mallador y del solucionador, con su licencia. **Requiere decisión del usuario** | I |
| 34.2 | Mallado de tetraedros y control de calidad | I, A |
| 34.3 | Apoyos, fuerzas y presiones sobre caras | I, K |
| 34.4 | Solución elástica lineal y resultados en el visor | I, K |
| 34.5 | Casos analíticos, convergencia e informe | I, QA |

**Entregables.** Estudio guardado en el documento, visualización y un informe que indique hipótesis y límites.

**Aceptación.** Una viga en voladizo de 100 mm y sección de 10 × 10 mm, con E = 200 GPa y 100 N en el extremo, se desplaza 0,2 mm según la teoría de vigas y soporta 60 MPa en el empotramiento. El desplazamiento calculado difiere menos del 2 % y se acerca a un valor estable al refinar la malla. Las reacciones equilibran las cargas. Un modelo sin apoyos suficientes se rechaza. La interfaz indica que no sustituye una validación de seguridad.

### Fase 35 · Manufactura y CAM

- **Objetivo.** Preparar la fabricación y comprobarla antes de llegar a la máquina.
- **Agentes.** J, A, K. **Depende de** 27-E1; las estructuras soldadas, de 30.1.
- **Punto de partida.** Chapa de uno o dos pliegues y simulación del fresado exterior de su desarrollo.

| Bloque | Tareas | Responsable |
|---|---|---|
| 35.1 | Chapa con más pliegues, pestañas, alivios y marcas en el DXF | J, A |
| 35.2 | Estructuras soldadas con perfiles, ingletes y lista de cortes | J |
| 35.3 | Moldes: línea de partición, cavidad y contracción | J, A |
| 35.4 | Trayectorias 2.5D: contornos, cajeras, taladrado y varias pasadas | J |
| 35.5 | Simulación del material retirado, colisiones y salida para una máquina concreta | J, K |

**Entregables.** Operaciones de fabricación, biblioteca de herramientas, simulación y salida identificada como no validada hasta probarla.

**Aceptación.** Una cajera de 40 × 20 × 5 mm hecha con una fresa de 6 mm retira 3 961,37 mm³, porque deja radios de 3 mm en las esquinas. La simulación detecta un avance rápido que atraviesa el material. Ningún programa se presenta como listo para mecanizar sin una prueba física registrada.

## 6. Pruebas y aceptación

### Comandos

Desde la raíz de la carpeta de trabajo. Consulta los [requisitos](README.md#abrir-o-compilar).

**Motor geométrico**

```sh
cmake -S engine -B build/engine \
  -DCMAKE_PREFIX_PATH="$(brew --prefix opencascade)" \
  -DBUILD_TESTING=ON
cmake --build build/engine --parallel
ctest --test-dir build/engine --output-on-failure
```

**Aplicación y pruebas de integración.** En una carpeta nueva, compila antes el helper: sin él se omiten las pruebas de MCP.

```sh
swift build --package-path mcp --scratch-path build/mcp
scripts/build-app.sh --test
```

**Integración completa con MCP y Codex.** `codex` debe estar en el PATH. La app de ChatGPT lo incluye:

```sh
export PATH="/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin:$PATH"
swift build --package-path mcp --scratch-path build/mcp
OTRIFORM_TEST_CODEX=1 scripts/build-app.sh --test
codesign --verify --deep --strict --verbose build/Otriform.app
```

Usa una configuración temporal y no envía peticiones a ningún modelo.

- **Si `codesign` falla con «resource fork, Finder information»**, la carpeta está sincronizada y macOS añadió atributos. Descomprime `build/Otriform-arm64.zip` en una carpeta sin sincronizar y verifica esa copia.
- **`build-app.sh` sustituye `build/Otriform.app`.** No lo ejecutes en la raíz mientras el usuario tenga abierta esa app.

### Defecto de Swift 6.4 con `SIMD3` y `await`

Una función asíncrona que conserva un `SIMD3<Double>` durante un `await` puede recibir un marco unos bytes corto y escribir en la memoria de quien la llama. Address Sanitizer no lo detecta. En la validación de E1 cerraba la suite con código 134 y ninguna función de la app estaba afectada. Guarda números sueltos en esas funciones. QA mide los marcos del ejecutable en cada entrega.

### Independencia de QA

- QA recibe los criterios de aceptación y el commit, no la explicación de por qué el código es correcto.
- Puede añadir pruebas, reproducir errores y devolver entregas. No corrige el código que valida.
- Comprueba que cada prueba nueva falla sin el cambio.
- Rechaza una entrega que relaja una tolerancia o elimina una prueba sin justificarlo.

### Criterios de cada entrega

- [ ] Compila sin errores.
- [ ] Pasan las pruebas del motor, de la app y de MCP.
- [ ] Hay casos válidos, inválidos y límites.
- [ ] Los documentos anteriores se abren con el mismo resultado.
- [ ] Guardar, reabrir, deshacer y rehacer conservan el cambio.
- [ ] No hay regresiones de volumen, dimensiones ni número de cuerpos.
- [ ] La interfaz está comprobada en la app, si corresponde.
- [ ] El informe incluye comandos, resultados y tolerancias para repetir las pruebas.
- [ ] Las pruebas omitidas o bloqueadas constan con su motivo.

### Pruebas manuales

QA las ejecuta en la app compilada al cerrar cada entrega con interfaz, sobre una copia de los documentos.

| Área | Recorrido |
|---|---|
| Interfaz | Usar la función desde su menú, cancelar, aplicar, deshacer y rehacer. Repetir con teclado y VoiceOver |
| Persistencia | Guardar, cerrar la app, reabrir y comparar medidas. Abrir un documento de versión 7 |
| Rendimiento | Medir apertura, edición y giro del visor con el reductor de la sección 8 y comparar con la entrega anterior |
| Intercambio | Abrir el STEP, DXF o PDF en una aplicación externa y anotar cuál y su versión |
| Asistente | Pedir la función en español, revisar la vista previa y aprobarla. Usa la cuenta del usuario: solo con su permiso |

## 7. Plantillas

Sustituye los campos entre corchetes.

### Encargo para el orquestador

> Actúa como orquestador de Otriform. Lee README-INTEGRACION.md completo y sigue la sección 3. Retoma el trabajo según el tablero y el registro de sesiones [o comienza la tarea ID]. Despliega como máximo [dos] agentes de desarrollo y uno de QA. Une cada entrega solo con el informe de QA aprobado. No publiques nada. Al terminar, actualiza el tablero e infórmame de lo integrado, lo pendiente y las decisiones que necesitas de mí.

### Encargo para un especialista

> Trabaja en Otriform como agente [rol] en la tarea [ID]. Carpeta [ruta], rama [rama], base [commit]. Lee las secciones 2, 4 y 6 de README-INTEGRACION.md y las instrucciones del repositorio.
>
> Contratos vigentes: [archivos y firmas]. Archivos compartidos que puedes modificar: [lista o ninguno].
>
> Haz el cambio más pequeño que cumpla la aceptación completa. Reutiliza lo que ya existe. Interfaz y mensajes en español. Incluye pruebas positivas, negativas y límites. Las operaciones geométricas pasan por `Kernel.queue`, y las unidades son mm, mm³, g, N y MPa.
>
> Si necesitas cambiar un contrato o un archivo que no te corresponde, detente e indica el símbolo y el cambio exacto. No cambies de rama, no publiques y no marques como probado algo que no ejecutaste. Entrega el informe de la sección 7.
>
> [Pega aquí el encargo de la tarea]

### Encargo para QA

> Actúa como QA independiente de Otriform. Valida la entrega [ID] en el commit [hash], en una carpeta propia creada desde ese commit. Lee la sección 6 de README-INTEGRACION.md y los criterios de aceptación de la tarea.
>
> Ejecuta las pruebas completas, añade las regresiones que falten y busca fallos fuera de los casos previstos. No corrijas el código de la entrega. Responde **aprobada** o **devuelta**, con cada criterio aprobado, fallido u omitido. Para cada fallo, indica los pasos, el resultado esperado y el obtenido.

### Informe de entrega

```text
Tarea y agente —
Carpeta, rama, base y commit —
Estado — lista para revisar / bloqueada / aprobada / devuelta
Qué puede hacer ahora el usuario y dónde —
Archivos modificados y nuevos —
Contratos que cambian —
Comandos ejecutados, resultados y tolerancias —
Compatibilidad con documentos anteriores —
Pruebas omitidas o bloqueadas, y motivo —
Limitaciones conocidas y pasos para reproducir fallos —
Tareas que desbloquea —
```

## 8. Proyecto de referencia: reductor de velocidad

Un mismo proyecto comprueba que las fases funcionan juntas. Parte de `examples/Transmision.otriform`, que contiene tres engranajes, dos transmisiones y un rodamiento. Trabaja sobre un documento nuevo: el ejemplo original se usa en las pruebas y en el menú de la app.

**Meta:** un reductor con piezas paramétricas, entre 50 y 100 componentes, movimiento, detección de interferencias, planos, lista de materiales y exportación STEP.

| Al cerrar la fase | El reductor debe |
|---|---|
| 27 | Tener carcasa, ejes y tapas controlados por variables. Cambiar la distancia entre ejes no rompe redondeos ni bocetos |
| 28 | Usar bocetos de carcasa y tapas definidos por completo |
| 29 | Incluir nervaduras, desmoldeo y patrones de tornillos en la carcasa |
| 30 | Reunir de 50 a 100 componentes, girar con la relación correcta y no tener interferencias |
| 31 | Tener planos de la carcasa y de un eje, y un plano de conjunto con lista de materiales |
| 32 | Exportarse a STEP con jerarquía, nombres y colores, y abrirse en otra aplicación |
| 33 | Incorporar una tapa con superficies de forma libre convertida en sólido |
| 34 | Tener un estudio de un eje o de la carcasa con convergencia de malla |
| 35 | Tener una pieza de chapa y otra mecanizada con su simulación |

**Relación de transmisión.** Compara el giro de salida con el cociente de dientes. QA anota en cada fase el número de componentes, el tiempo de apertura y el de edición, para detectar pérdidas de rendimiento.
