# Otriform · Fase 29 · Modelado avanzado de sólidos

Plan de integración multiagente para piezas mecanizadas y de plástico. Al terminar, el usuario podrá editar una carcasa con desmoldeo, nervaduras, detalles variables y patrones, y crear sólidos por barrido libre o transición guiada. Cada operación tendrá historial, vista previa, reparación de referencias y acceso desde el asistente y MCP.

**01/01/2027 · Fase 29 implementada y abierta.** E1 a E6 están en `main` local, aprobadas solo en lo automatizado ([dictamen](docs/FASE-29-QA.md), no independiente; [rendimiento](docs/FASE-29-RENDIMIENTO.md)). Para cerrarla faltan las pruebas a mano, un STEP en otro CAD y el dictamen de 28.25.

[Arranque y ramas](#arranque) · [Tablero](#3-tablero-de-ejecución) · [Encargos técnicos](#implementacion) · [Pruebas y cierre](#7-integración-pruebas-y-cierre)

[Plan maestro](README-INTEGRACION.md) · [Dependencias de la fase 28](README-FASE-28.md) · [Pruebas del proyecto](README-INTEGRACION.md#6-pruebas-y-aceptación)

## 1. Punto de partida y dependencias

- **27-E1** aporta referencias persistentes. Reutilizar también el grafo, la regeneración incremental, las fórmulas y las configuraciones que ya existen. Registrar las comprobaciones pendientes de 27.12 por separado.
- **28-E1 y E2** ya incorporan restricciones y regiones en la base revisada. Su registro indica que faltan pruebas manuales y de VoiceOver. Comprobar el estado al iniciar. Para 29-E3 usar el contrato de región y construcción de 28-E2.
- **28-E3** permite tomar proyecciones asociativas como referencias del trazado. El caso de vértice aislado sigue pendiente en la fase 28. **28-E4** habilita splines. **28-E5** aporta trayectorias espaciales y el barrido circular 3D. Exigir sus contratos probados antes de integrar los casos correspondientes de 29-E4 y E5.
- Pueden empezar 29-E1 y E2 sin esperar a los barridos 3D. Si la fase 28 sigue activa, trabajar en ramas separadas, acordar con su orquestador el turno de los archivos compartidos y repetir QA sobre la base combinada.
- Hoy hay redondeo y chaflán de una medida, patrones de cuerpos y cortes, barridos circulares planos y espaciales y transición entre dos perfiles. Conservar esas rutas y sus resultados para archivos antiguos. El documento revisado usa la versión 16 y el catálogo tiene 52 operaciones. Verificar ambos valores de nuevo al iniciar.

Quedan fuera de esta fase el conversor CATIA, los ensambles, los moldes completos, las superficies abiertas independientes y el mecanizado. La entrega de desmoldeo trabaja sobre sólidos.

## 2. Equipo y turnos

Máximo de cuatro sesiones simultáneas para el equipo. ORQ coordina, dos especialistas desarrollan y QA valida de forma independiente. Los turnos de la tabla son sucesivos dentro de cada entrega. Cada pareja trabaja en paralelo solo después de recibir un contrato común.

| Rol | Responsabilidad y límites |
|---|---|
| ORQ | Fija contratos, reserva archivos compartidos, revisa cambios, integra y actualiza el tablero. |
| A · Geometría | Operaciones exactas de Open CASCADE, validación de sólidos y procedencia de caras. |
| D · Modelado | Parámetros, evaluación de operaciones, nervaduras, patrones y construcción de perfiles. |
| B · Motor paramétrico | Identidad topológica, entradas del grafo, migración, reparación y regeneración. |
| K · Interfaz | Selección, inspector, vista previa, controles accesibles y mensajes de error. |
| L · Asistente | Catálogo compartido, guía, contexto, construcción de propuestas y pruebas del helper. |
| M · Rendimiento | Compara tiempos, memoria y trabajo recalculado. Optimiza solo tras medir. |
| QA | Prepara casos independientes, reproduce fallos y emite dictamen sobre el commit integrado. No corrige el código evaluado. |

| Entrega | Primer turno | Segundo turno | Tercer turno | Dependencia para aprobar |
|---|---|---|---|---|
| E0 · Base | A y B auditan motor y documentos | ORQ fija contratos | QA registra la base | 27-E1 |
| E1 · Detalles | A y D | B y K | L y QA independiente | E0 |
| E2 · Desmoldeo | A y D | B y K | L y QA independiente | E1 |
| E3 · Nervaduras | D y A | B y K | L y QA independiente | E2 y 28-E2 |
| E4 · Patrones | D y B | A y K | L y QA independiente | E3 y trayectorias usadas de la 28 |
| E5 · Barrido y transición | A y D | B y K | L y QA independiente | E4, 28-E4 y 28-E5 |
| E6 · Cierre | M y L | Correcciones por sus autores | QA y ORQ | E1 a E5 |

En el tercer turno QA prepara los casos de integración mientras L termina. Su dictamen se emite después de integrar los cambios de L. El segundo puesto de desarrollo queda disponible para correcciones.

## 3. Tablero de ejecución

Solo ORQ cambia los estados. Usar la leyenda del [tablero maestro](README-INTEGRACION.md#1-tablero-de-progreso). Cada fila indica el resultado que debe entregar el responsable.

| ID | Responsable | Resultado | Depende de | Estado |
|---|---|---|---|---|
| 29.00 | ORQ | Base reproducible, estado de 27/28, archivos y turnos reservados | 27-E1 | 🟢 |
| 29.01 | A, B | Inventario de topología, perfiles, versiones y operaciones antiguas | 29.00 | 🟢 |
| 29.02 | ORQ, QA | Contratos registrados y mediciones de referencia independientes | 29.01 | 🟢 |
| 29.03 | A | Redondeo variable y chaflán de dos distancias en C++ | 29.02 | 🟣 |
| 29.04 | D | Parámetros de detalle, orientación y validación Swift | 29.02 | 🟣 |
| 29.05 | B, K | Identidad de extremos, cara de referencia e inspector | 29.03–04 | 🟣 |
| 29.06 | L | Propuestas y prueba MCP de ambas operaciones | 29.05 | 🟣 |
| 29.07 | QA | Dictamen E1 | 29.06 | 🟣 |
| 29.08 | A | Desmoldeo con selección múltiple y plano neutro | 29.07 | 🟣 |
| 29.09 | D | Parámetros, sentido, ángulo y límites | 29.07 | 🟣 |
| 29.10 | B, K | Referencias múltiples, flecha y previsualización | 29.08–09 | 🟣 |
| 29.11 | L | Propuesta y prueba MCP de desmoldeo | 29.10 | 🟣 |
| 29.12 | QA | Dictamen E2 | 29.11 | 🟣 |
| 29.13 | D | Trazado, espesor, lado y extensión de nervadura | 29.12, 28-E2 | 🟣 |
| 29.14 | A | Generación, recorte y unión de refuerzos | 29.12, 28-E2 | 🟣 |
| 29.15 | B, K | Enlace al boceto, selección y edición del refuerzo | 29.13–14 | 🟣 |
| 29.16 | L | Propuesta y prueba MCP de nervadura | 29.15 | 🟣 |
| 29.17 | QA | Dictamen E3 | 29.16 | 🟣 |
| 29.18 | D | Repetición de operaciones y distribuciones | 29.17 | 🟣 |
| 29.19 | B | Dependencias e identidad estable de instancias | 29.17 | 🟣 |
| 29.20 | A, K | Posiciones sobre curva, simetría y editor de patrón | 29.18–19 | 🟣 |
| 29.21 | L | Propuestas y pruebas MCP de los cuatro patrones | 29.20 | 🟣 |
| 29.22 | QA | Dictamen E4, incluidos caminos espaciales | 29.21, 28-E4/E5 | 🟣 |
| 29.23 | A | Barrido libre y transporte de la sección | 29.22 | 🟣 |
| 29.24 | D | Transición de varias secciones con guías | 29.22 | 🟣 |
| 29.25 | B, K | Orden y orientación de perfiles, guías, historial y edición | 29.23–24 | 🟣 |
| 29.26 | L | Propuestas y pruebas MCP de barrido y transición | 29.25 | 🟣 |
| 29.27 | QA | Dictamen E5 | 29.26 | 🟣 |
| 29.28 | M, L | Mediciones y regresión completa de chat y MCP | 29.27 | 🟣 |
| 29.29 | QA | Caso integral, documentos históricos y pruebas manuales | 29.28 | 🟡 |
| 29.30 | ORQ | Guía, registro, tablero y cierre local | 29.29 aprobada | 🟡 |

<a id="arranque"></a>
### 29.00 · Arranque sobre la base actual

**ORQ · Comprobación previa.** La rama local `integracion/29-E1` ya tiene carpeta. El 01/01 estaba limpia en `b520d7f`, 43 commits por detrás de `main` en `5712855`, sin commits exclusivos. Estas son las comprobaciones para el siguiente turno de implementación.

```sh
cd ~/Otriform-trabajo/29-E1
git status --short --branch
git rev-list --left-right --count HEAD...main
git log -1 --oneline main
git merge-base --is-ancestor HEAD main
```

1. Confirmar rama, limpieza y ascendencia. Solo si la rama está limpia y es antecesora, ejecutar `git merge --ff-only main` en esa carpeta y registrar `git rev-parse HEAD`. Si ha divergido, preservar la carpeta y revisar los commits exclusivos en una rama de integración nueva. No reiniciar la rama ni sobrescribir cambios.
2. Este plan está en la raíz de trabajo y todavía no está versionado en la base inspeccionada. ORQ debe incorporar únicamente la documentación del plan y su enlace al preparar la rama de integración. Comprobar el diff antes de registrar el commit local. Excluir las dos bajas de ejemplos. Entregar a todos los agentes la misma revisión del contrato.
3. **A y B** comparan las firmas del motor y los tipos Swift con 29.02. B comprueba `Project.currentVersion`, las referencias y el catálogo. **QA** ejecuta la sección 7 en esa misma base y registra por separado los fallos heredados. Cualquier cambio de firma o versión se resuelve antes de abrir ramas de desarrollo.
4. **ORQ** marca 29.00 aprobada solo con base reproducible, inventario confirmado y referencia de QA registrada. 29.01 y 29.02 conservan su evidencia histórica. Anotar la revalidación con el nuevo hash. Al cambiar la base, volver a comparar los casos afectados.
5. **Dependencia de la 28.** En `main` están integradas E3, E4 y E5. E5 entró sin validar y hay trabajo parcial de 28.26 y 28.27. Antes de aprobar patrones sobre trayectorias espaciales o E5 exigir dictamen de 28.25 sobre la base efectiva, y pruebas de regresión de splines, STEP y barrido. No dar por cerrado 28-E6. Mantener separadas las pruebas de bocetos y las de sólidos.

#### Registro original de reservas del 31/12/2026 · Solo histórico

- **Base.** `b520d7f`. Carpeta `~/Otriform-trabajo/29-E1`, rama `integracion/29-E1`. Los cambios sin registrar de la raíz (este plan, su enlace en el plan maestro y las dos bajas de `examples/`) no forman parte de la base y se conservan.
- **Fase 27.** E1, E2 y E3 están en `main`. El tablero maestro no refleja el estado posterior a E2; no se corrige desde esta fase. 27.12 sigue pendiente.
- **Fase 28.** E1 y E2 están en `main` sin las pruebas manuales ni VoiceOver. **E3 está activa y sin fusionar**: `integracion/28-E3` (`686c75a`), devuelta por QA en `0b345e4`, con correcciones sin commit en `28.12`.
- **Archivos compartidos.** 28-E3 cambia `otriform.h`, `operations.cpp`, `Model.swift`, `OperationBuilder.swift`, `Otriform.swift`, `LinkedCopies.swift`, `StepGraph.swift` y `ChatDesign.swift`. 29-E1 trabaja en su rama, no toca esas carpetas y repite QA sobre la base combinada cuando E3 llegue a `main`.
- **Turnos de E1.** A (`engine/`) y D (parámetros y validación), después B y K, después L. Las cesiones de archivos se registran con los contratos (29.02).

## 4. Contratos comunes de integración

**Antes de delegar.** ORQ registra en este documento las firmas C y tipos Swift acordados, unidades, claves de fórmulas, campos del catálogo y archivos cedidos a cada agente. Mantener el [contrato de topología de la fase 27](README-INTEGRACION.md#contrato-vigente-entre-a-y-b). Los nombres de operación de la sección 6 son los identificadores propuestos para esta fase.

- **Motor.** Añadir puntos de entrada sin cambiar firmas antiguas. Usar mm y grados en la frontera de la app. Convertir a radianes al entrar en OCCT cuando corresponda. Validar valores finitos, índices y tamaños. Devolver un sólido cerrado y válido con volumen positivo o un error localizado. Nunca entregar resultados parciales.
- **Topología.** Registrar caras conservadas, generadas y nuevas mediante `FX_KEPT`, `FX_GENERATED` y `FX_NEW`. Derivar los papeles de entidades persistentes, extremos y repeticiones. Probar una operación posterior sobre cada clase de cara. Los números de cara y arista solo son válidos en la revisión donde se eligieron.
- **Documento.** Nuevas operaciones tipadas con entradas UUID, referencias persistentes y parámetros editables. Registrar todas las entradas en el grafo, incluidos perfiles, caras, operaciones semilla, trayectorias y guías. Consumir solo los cuerpos transformados. Una referencia perdida o ambigua detiene ese paso y sus dependientes hasta repararla. Evitar ciclos y referencias hacia delante.
- **Versiones.** Tomar la versión efectiva al integrar cada entrega. Si lectores anteriores perderían información, reservar con ORQ la siguiente versión libre, coordinada con la fase 28. Mantener la lectura de documentos históricos sin reinterpretar detalles, patrones o transiciones previos. Añadir ejemplos de migración determinista.
- **Edición.** Conectar medidas continuas a las variables y fórmulas existentes. Los recuentos son enteros. Comprobar las configuraciones inactivas cuando cambien fórmulas compartidas. Incluir supresión, reordenación, copias enlazadas y regeneración incremental.
- **Interfaz.** Seleccionar entradas, mostrar sentido y cotas, previsualizar sobre una copia y confirmar en un solo paso de deshacer. Descartar cálculos obsoletos. Un fallo o cancelación mantiene el documento, la selección y el último sólido válido. Ofrecer edición por teclado, etiquetas de VoiceOver y mensajes que identifiquen la entrada a corregir.

### Contratos de 29-E1 (29.02, fijados por ORQ)

**Motor (A).** `fx_edges` no cambia. Números en base 1, como en `FXEdgeTopology`.

```c
// La ley va de startRadius en startVertex a endRadius en el otro extremo.
FXShape *fx_fillet_linear(const FXShape *base, uint32_t edge, uint32_t startVertex,
                          double startRadius, double endRadius, FXError *error);
// distance se mide en face, una de las dos caras de edge; other, en la otra.
FXShape *fx_chamfer_distances(const FXShape *base, uint32_t edge, uint32_t face,
                              double distance, double other, FXError *error);
int fx_vertex_point(const FXShape *shape, uint32_t vertex, FXVector *point, FXError *error);
```

- Se rechazan: costura (preguntada a la forma original), arista cerrada o degenerada, contorno que se propaga a más de una arista y medidas fuera de 0,001–10 000 mm.
- El resultado es un único sólido válido, con volumen distinto al de la base y sin crecer su envolvente.
- Procedencia como en `dressEdges` (`FX_KEPT`, `FX_GENERATED`), sin papeles nuevos.
- En E1, solo aristas rectas y arcos. Otras curvas se admiten cuando se mida que el radio es lineal en longitud de arco.

**Documento (D, B).** Se amplía `Detail`, sin casos nuevos de `Operation`.

- `DetailKind`: `variableFillet`, `asymmetricChamfer`.
- `Detail` gana, opcionales: `second: Double?` (radio final o distancia B), `anchor: EdgeAnchor?` (`first`, `second: Set<FaceName>`, `twin: Twin?`; se codifica ordenado), `anchorNumber: UInt32?` (vértice inicial o cara A, solo en la revisión actual) y `startMm: [Double]?` (solo propuestas).
- Identidad del extremo: caras de las aristas que tocan el vértice, menos las dos de la arista. Vale solo si encaja exactamente una asignación. Si no, el paso se detiene.
- Fórmulas: `size` (radio inicial o A) y `size2` (final o B). Los dos tipos exigen una arista.
- **Versión prevista 17.** Las versiones 14, 15 y 16 ya corresponden a proyecciones, splines y trayectorias 3D. Confirmar la siguiente libre al integrar. Las versiones antiguas conservan su comportamiento. No aceptar un detalle nuevo sin su segunda medida o sin poder identificar el anclaje.

**Asistente (L).** `variable_fillet`: `target`, `edgeNumber`, `startMm`, `radiusMm`, `endRadiusMm`, `resultRef`, `name`. `asymmetric_chamfer`: `target`, `edgeNumber`, `faceNumber`, `distanceMm`, `distance2Mm`, `resultRef`, `name`. El catálogo pasa de 52 a 54 tipos.

**Cesiones de archivos, turno 1.** A: `engine/include/otriform.h`, `engine/src/operations.cpp`, `engine/tests/`. D: `app/Model.swift`, `app/Equations.swift`, `tests/ConstraintDocumentChecks.swift`. Nadie más toca archivos compartidos.

### Mediciones de referencia de E1 (29.02, fijadas por QA antes de implementar)

Caja de 60 × 40 × 10 mm, arista superior de 60 mm, x medida desde `startVertex`.

- **Redondeo 2 → 5.** r(x) = 2 + x/20, con sección circular en el plano normal a la arista (supuesto sin comprobar en OCCT). V = 24 000 − 780(1 − π/4) = 23 832,61057 mm³. Medir r en x = 0, 15, 30, 45 y 60: 2; 2,75; 3,5; 4,25; 5.
- **Chaflán 2 × 4 y 4 × 2.** V = 23 760 en ambos. La orientación se comprueba por caras: con la distancia A = 2 en la superior, superior 2280 y lateral 360; con A en la lateral, 2160 y 480. Con A en la superior, 12 × 2 es válido (V = 23 280) e invertido se rechaza.
- **Valores iguales.** Redondeo r = 2, 3,5 y 5: 23 948,49556; 23 842,26765; 23 678,09725. Chaflán 2 × 2 y 4 × 4: 23 880 y 23 520.
- **Rechazos.** Redondeo 2 → 11 u 11 → 2; chaflán con más de 10 en la lateral o de 40 en la superior; medidas fuera de rango o no finitas; índices ajenos; costura, arista cerrada y contorno propagado. Justo en 10: error o sólido válido según el contrato.
- **Reapertura.** Largo 80: redondeo 31 776,81409, chaflán 31 680. Largo 40: 15 888,40704 y 15 840. Bajar el alto a 4 con radio final 5 detiene el paso y volver a 10 lo recupera.
- **Tolerancias.** Cotas y centroides ≤ 0,001 mm; volumen prismático y de redondeo constante, y áreas planas, relativo ≤ 10⁻⁶; sección del redondeo ≤ 0,01 mm radial; redondeo variable V ± 0,05 mm³, áreas ± 0,1 mm² y áreas de sección ± 0,05 mm².

<a id="implementacion"></a>
## 5. Encargos y aceptación por entrega

### Cómo repartir una entrega sin romper la compilación

- **Inicio.** ORQ crea una rama por tarea y especialista desde el último commit aprobado, por ejemplo `fase29/29.03-motor` y `fase29/29.04-parametros`. En tareas compartidas se añade el rol al nombre de la carpeta. El acuerdo escrito indica base, entradas, salidas, archivos exclusivos, prueba mínima y responsable de integración.
- **Turno 1.** A implementa y prueba las funciones C o publica los auxiliares internos acordados. D desarrolla tipos y validación sin invocar símbolos aún ausentes. En E4 trabajan D y B sobre el mismo contrato de semilla. En E5 ORQ extrae primero las firmas comunes de construcción de curvas. Las ramas deben compilar por separado.
- **Unión.** ORQ incorpora primero los contratos y el motor, después los tipos y la evaluación Swift. Si una rama necesita el resultado de la otra, reanudarla desde esa integración. No fusionar implementaciones provisionales que devuelvan éxito sin geometría.
- **Turno 2.** B integra evaluación, dependencias y referencias. K trabaja en vistas y acciones con un borrador local. ORQ conecta el estado compartido una vez que B entrega. En E4 A incorpora el transporte de marcos y K consume su resultado. Cada cambio del inspector debe recorrer la misma evaluación que la aprobación.
- **Turno 3.** L recibe el commit integrado del inspector. QA prepara casos externos al código del autor. Una vez incorporado L, ORQ entrega a QA el hash final. QA no valida una suma de resultados de ramas separadas.
- **Salida.** Cada especialista devuelve ID, base, commit, archivos, pruebas con resultados, limitaciones, pasos para reproducir y siguiente dependencia. El agente devuelve a ORQ cualquier cambio que requiera editar un archivo de otro turno.

### Puntos de integración que debe revisar cada agente

| Responsable | Entrada del proyecto | Trabajo verificable |
|---|---|---|
| A | `engine/src/operations.cpp`, `profiles.cpp` e historial de OCCT | Conservar la procedencia, validar la forma y añadir pruebas directas del puente C, incluidos índices fuera de rango. |
| D y B en turnos distintos | `Model.swift`, `Equations.swift`, `TopologyReference.swift` | Decodificar, resolver fórmulas, fijar referencias, evaluar el sólido, conservar el material y traducir nombres de caras. |
| B | `ChatDesign.swift` para `Operation.inputs`, `StepGraph.swift` y `LinkedCopies.swift` | Distinguir cuerpos consumidos de entradas solo leídas. Revisar sustitución, propagación, supresión, reordenación y caché. Ceder después el contexto a L. |
| K | Inspector, selector del visor y `Otriform.swift` por turno | Añadir menú y edición de operaciones guardadas. Probar selección incompleta, inversión de sentido, cancelar y reparar. |
| L | `Automation.swift`, `OperationCatalog.swift`, `OperationBuilder.swift` y contexto del chat | Exponer los campos de cada tipo, validar aliases e IDs, enlazar la misma evaluación y recompilar el helper. |
| QA | `engine/tests/`, `tests/WorkspaceChecks.swift` y pruebas específicas | Registrar las nuevas pruebas en el ejecutor y demostrar que se ejecutan. Comparar con la base, sin modificar la implementación. |

### 29-E1 · Secuencia inicial lista para delegar

| Encargo | Trabajo independiente | Evidencia antes de integrar |
|---|---|---|
| A · 29.03 | Implementar las tres firmas de 29.02. Compartir la validación e historial de `dressEdges` sin modificar la semántica de `fx_edges`. Confirmar el extremo de inicio con la orientación real de la curva. | Pruebas C++ de ambos sentidos, radio constante y variable, caras adyacentes, topología inválida y forma resultante. |
| D · 29.04 | Ampliar `DetailKind`, títulos, unidades, `Detail` y claves de fórmula. Separar la validación de los valores del enlace al motor. | Documentos históricos, codificación de anclaje ordenada y rechazo de una segunda medida ausente o inválida. |
| ORQ · Unión | Conectar la evaluación de cada tipo por separado. Hoy el ramal distinto de vaciado termina en `fx_edges`. Evitar que un tipo nuevo caiga en el redondeo constante. | Compilar todos los consumidores de `DetailKind` y verificar que los detalles anteriores mantienen su volumen. |
| B · 29.05 | Resolver el anclaje antes de evaluar, volver a fijarlo al reparar y revisar las copias. Conservar `startMm` solo durante la propuesta. | Renumeración y giro de una pieza, cambio de longitud, pérdida de extremo, reparación y reapertura. |
| K · 29.05 | Añadir dos campos de medida y una acción para intercambiar extremos o caras. Desactivar selección de todas las aristas para ambos tipos. | Comparar el sentido indicado, la vista previa y el sólido aprobado. Un solo deshacer restaura el original. |
| L · 29.06 | Implementar los dos esquemas de 29.02. Aceptar `startMm` solo como tres coordenadas finitas coincidentes con un único extremo de la arista de esa revisión. | Casos de inicio ambiguo, cara ajena, revisión antigua, propuesta rechazada y aprobada desde chat y MCP. |
| QA · 29.07 | Medir secciones independientemente del valor almacenado. Contrastar primero la hipótesis de radio y volumen de 29.02. | Si la ley de OCCT no satisface el contrato, registrar las muestras y devolver a A. No ajustar tolerancias para hacer pasar el caso. |

#### Comportamiento y aceptación de E1

**A y D.** Comenzar con una arista abierta de dos caras adyacentes. Interpolar linealmente el radio por longitud de arco entre extremos identificables. Para el chaflán, asociar la primera distancia a una cara elegida y la segunda a la otra. Rechazar costuras, aristas cerradas sin inicio inequívoco y medidas que colapsen el sólido.

**B y K.** Mostrar marcadores de inicio y fin o de caras A y B. Permitir invertirlos explícitamente. Una regeneración que invierta el orden interno de la arista debe conservar los valores en sus extremos físicos. Si no se pueden identificar, pedir reasignación.

**QA.** En una caja de 60 × 40 × 10 mm, redondear una arista de 60 mm de 2 a 5 mm. Medir ambos extremos y 3,5 mm en el punto medio mediante secciones normales. Verificar un chaflán 2 × 4 mm sobre caras perpendiculares y repetir tras invertir la cara de referencia. Probar valores iguales contra las herramientas antiguas, un radio inviable y la reapertura tras cambiar el largo.

### 29-E2 · Ángulo de desmoldeo

**Implementación 29.08–12.** Introducir una operación de desmoldeo con cuerpo, referencia del plano neutro, lista ordenada de caras únicas, magnitud angular y sentido. La clave de fórmula es `angle`. El contrato C propuesto es `fx_draft_faces`, con cuerpo, cara neutra, arreglo de caras, cantidad, ángulo firmado en grados y error.

1. A reutiliza el marco plano de `faceAxes` y `fx_frame`. Determinar el sentido hacia el material en la base antes de aplicar el signo elegido. Probar explícitamente la cara inferior, cuya normal exterior apunta hacia abajo.
2. D valida todas las selecciones contra el mismo cuerpo y revisión, con ángulo finito mayor que 0° y menor que 90°. A procesa la lista completa y devuelve el índice de la cara fallida en el diagnóstico. Mantener intacta la entrada si falla una sola.
3. B resuelve todas las caras antes de evaluar. K permite cambiar la selección lateral sin perder la neutra. L expone `target`, `neutralFaceNumber`, `faceNumbers`, `angleDegrees` e `inward`. QA añade un detalle sobre una pared modificada, altera el ángulo y comprueba que la pared seleccionada sigue siendo la misma.

**A y D.** Usar una cara plana como plano neutro, las caras laterales seleccionadas y la normal orientada del plano como dirección. Definir sentido interior o exterior en el inspector. Rechazar ángulo cero, caras duplicadas, inclusión de la cara neutra, inversión de paredes y resultados inválidos. Aplicar las caras como una sola operación.

**B y K.** Guardar la referencia del plano y de cada lateral. Mostrar la dirección de extracción y resaltar la cara problemática si falla el conjunto. Permitir modificar el ángulo sin volver a seleccionar las caras.

**QA.** Caja de 60 × 40 × 10 mm, base fija y cuatro paredes a 3° hacia dentro. Con `d = 10 tan(3°)`, la cara superior mide `60 − 2d` por `40 − 2d`, aproximadamente **58,952 × 38,952 mm**. El volumen es `24 000 − 1 000d + 40d²/3`, aproximadamente **23 479,58 mm³**. Comparar también la base, el sentido exterior, una sola pared y un ángulo imposible.

### 29-E3 · Nervaduras y refuerzos

**Implementación 29.13–17.** La operación recibe el cuerpo, la cara plana de apoyo, el UUID del trazado abierto, espesor, lado, sentido y terminación. Usar `thickness` y `height` como claves. La altura solo aplica a terminación fija.

1. D conserva el trazado independiente y define sus coordenadas 2D en el marco de la cara de apoyo. Previsualizar el origen y los ejes locales. No modificar los datos del boceto ni exigir que un camino abierto adquiera soporte propio.
2. A crea una herramienta de nervadura desde `FXLoop` abierto y `FXFrame`. Generar los dos offsets, unir los extremos y comprobar el perfil resultante. No enviar una curva abierta al contrato de región cerrada de `fx_relief_region`.
3. Para primer contacto, buscar el menor avance positivo de la sección completa que toque otra cara del cuerpo en esa dirección, excluyendo el apoyo. Rechazar si no hay tope o se pierde la unión. Devolver el tope identificado para comprobar su referencia al regenerar.
4. Separar la construcción de la herramienta de la fusión para que E4 pueda reproducirla sin guardar un segundo sólido en el archivo. B registra cuerpo y trazado como entradas, consume solo el cuerpo y conserva el material. K muestra la dirección y el lado. L diferencia en el esquema altura fija y primer contacto. QA comprueba que editar la cara de apoyo mueve el refuerzo y que perderla exige reparación.

**D y A.** Crear una pared desde un trazado abierto, continuo y plano. Usar espesor centrado o a un lado, dirección reversible y altura fija o hasta el primer contacto en la dirección elegida. Excluir construcción. Recortar contra el cuerpo y fusionar el material añadido. Rechazar autointersecciones, refuerzos desconectados, contacto solo por arista y extensión sin límite encontrado.

**B y K.** Seleccionar cuerpo y trazado, mostrar el lado del espesor y la terminación. Conservar la dependencia del boceto. La cara límite se vuelve a resolver al modificar la pieza. Un cambio ambiguo requiere reparación.

**QA.** Sobre una base de 60 × 40 × 5 mm añadir un refuerzo rectangular de 40 × 2 × 10 mm íntegramente sobre la cara superior. Esperar un cuerpo de **12 800 mm³**. Con espesor 3 mm esperar **13 200 mm³**. Probar dos nervaduras que se cruzan sin contar dos veces el solapamiento, cambio de lado, un límite móvil y un trazado exterior.

### 29-E4 · Patrones de operaciones

**Implementación 29.18–22.** Crear `Operation.featurePattern(seed: UUID, distribution: …)` aparte de `Operation.pattern`. La semilla debe ser el resultado visible de una operación admitida. La distribución guarda el sentido, sus referencias y los datos de cada modalidad.

1. D recupera la herramienta exacta de la semilla con sus parámetros ya evaluados. Aplicar únicamente los índices `1..<count` al cuerpo que ya contiene la instancia cero. Conservar el signo aditivo o sustractivo. Interrumpir antes de confirmar si una instancia resulta inválida.
2. B incluye la semilla y la curva en `Operation.inputs`. Solo la semilla es `reshaped`. La trayectoria se consulta y nunca se consume como `tool`. Revisar las dependencias de la geometría de entrada de la semilla al reutilizar la caché, incluso cuando su cuerpo base esté oculto.
3. Identificar las caras por operación del patrón, índice de réplica y origen de la herramienta. Conservar los índices supervivientes al variar el recuento. Una referencia eliminada debe quedar detenida sin reasignarse a la copia más cercana.
4. A calcula el marco inicial en el extremo seleccionado de la trayectoria. Usar transformaciones relativas al marco de inicio, con inversión explícita. En curva abierta usar `L/(n−1)` y en cerrada `L/n`. Rechazar un marco indeterminado. No limitar el movimiento espacial a los giros axiales de `Repetition.placement`.
5. K conserva la selección de la semilla al cambiar de modalidad y muestra el total con original incluido. L expone cuatro tipos separados. Vincular el paso lineal a `distance` y el ángulo circular a `angle`. QA comprueba supresión de la curva, propagación en copias, visibilidad y material después de reducir y ampliar el recuento.

**D y B.** Repetir la contribución de una operación semilla sobre su cuerpo resultante. Admitir perforación, corte o relieve de perfil y nervadura. Reconstruir la herramienta aditiva o sustractiva desde los parámetros y referencias de la semilla. Rechazar operaciones sin herramienta reproducible. Mantener las herramientas actuales de copia de cuerpos.

**A y K.** Ofrecer cuatro distribuciones. El recuento total incluye la semilla y va de 2 a 128, salvo simetría que crea una sola réplica. Usar paso y dirección en lineal, eje y ángulo total en circular, posiciones equidistantes por longitud de arco en curva y plano de reflexión en simetría. En una vuelta completa excluir la posición final duplicada. En curva permitir orientación fija o seguida por transporte continuo desde el marco inicial. Identificar la instancia que falla y descartar el patrón entero si una copia sale de la pieza o no produce el efecto solicitado.

**QA.** En una placa de 100 × 60 × 10 mm, colocar cuatro taladros pasantes de diámetro 6 mm con centros en X = 20, 40, 60 y 80 mm e Y = 30 mm. Esperar **60 000 − 360π mm³**. Cambiar el diámetro de la semilla y comprobar las cuatro posiciones. Verificar seis instancias a 360°, una simetría involutiva y espaciado sobre una curva no uniforme. Reducir el recuento y verificar que las referencias de instancias eliminadas no saltan a las restantes. Comparar también 2 y 128 instancias.

### 29-E5 · Barrido libre y transición guiada

**Implementación 29.23–27.** Introducir operaciones independientes de `sweep` y `loft`. Reutilizar el camino circular y la transición histórica como casos de control. ORQ registra antes del reparto las firmas internas comunes en `internal.hpp` y las fuentes nuevas en CMake.

1. A comparte la construcción de curvas exactas de `profileWire` y `pathWire` en lugar de convertir splines en segmentos. Recibir la sección como `FXLoop` con su `FXFrame` y resolver la trayectoria plana o `FXPath3` mediante los constructores existentes. Validar primero una sección y trayectoria rectas y después una spline espacial.
2. D representa cada sección por UUID del boceto, región persistente, marco, desfase, inicio y sentido. Guardar las guías como entradas independientes. Implementar primero la transición sin guías y luego añadir las superficies limitadas por cada pareja de guías y secciones. Probar explícitamente una única guía como línea de cierre de la sección.
3. B deriva las caras laterales del par de secciones contiguas, tramo y guía. No extender la numeración antigua `100 + 128 × i + j` a tres o más perfiles. Al reordenar secciones, detener las referencias cuya correspondencia se perdió. Ningún perfil o guía se consume como cuerpo.
4. K dibuja los marcos y conectores antes de construir. L conserva el orden de las secciones y sus opciones en cada propuesta. QA muestrea el interior de cada guía entre secciones y mide la distancia a la superficie resultante, con objetivo máximo de 0,001 mm en las piezas de prueba. Unir los extremos por sí solo no satisface el criterio.

**A.** Barrer una sección plana cerrada seleccionada por región y sin huecos por una trayectoria abierta 2D o 3D. Anclar el perfil al inicio, exigir que el plano inicial sea normal a la tangente y transportar el marco sin giros bruscos. Detectar discontinuidades o autointersecciones. Conservar el barrido circular anterior.

**D.** Crear una transición sólida por dos o más secciones cerradas, simples y sin huecos en planos definidos. Para perfiles paralelos permitir desfases explícitos por sección. Aceptar cero o más guías longitudinales. Cada guía debe cruzar cada sección una vez, en orden. Dividir los contornos en puntos correspondientes y construir superficies por tramos que respeten las guías. Coser, cerrar y validar el sólido. Si una guía no puede satisfacerse, rechazar la transición. Una transición sin guías no sustituye a una guiada fallida.

**B y K.** Guardar orden, orientación, punto inicial y región de cada sección, además de las guías. Permitir reordenar y cambiar el sentido de los perfiles antes de aplicar. Mostrar los conectores y localizar cruces o guías incompatibles.

**QA.** Barrer un rectángulo de 8 × 5 mm por una recta de 100 mm y obtener **4000 mm³**. Repetir en una spline espacial y verificar continuidad, cierre y secciones normales. Para tres cuadrados concéntricos de lados 10, 15 y 20 mm a alturas 0, 15 y 30 mm, con guías rectas entre vértices homólogos, esperar **7000 mm³**. Desplazar una guía manteniendo los cruces y comprobar que varía la superficie y contiene la guía. Probar una guía ausente, una que cruza dos veces y una trayectoria que se corta.

## 6. Asistente y MCP por entrega

L usa el catálogo compartido por la app y el helper. Las propuestas conservan el documento, la revisión, los alias y la aprobación actuales. Cada operación se añade en su entrega, una vez que el motor y el inspector la soportan.

| Entrega | Tipos propuestos | Entradas específicas |
|---|---|---|
| E1 | `variable_fillet`, `asymmetric_chamfer` | Arista orientada y radios inicial y final, o cara adyacente y dos distancias |
| E2 | `draft_faces` | Cara neutra, laterales, ángulo y sentido |
| E3 | `rib` | Trazado, espesor, lado, sentido y terminación |
| E4 | `linear_feature_pattern`, `circular_feature_pattern`, `curve_feature_pattern`, `mirror_feature` | Semilla y parámetros de distribución |
| E5 | `profile_sweep`, `guided_loft` | Sección y trayectoria, o secciones ordenadas, desfases y guías |

- Reutilizar los identificadores de pasos y regiones existentes. Los bocetos que todavía no puedan crearse en el chat se eligen en el documento. Si falta una selección, pedirla al usuario.
- Actualizar guía, esquema, lectura de operaciones, contexto y resumen de cambios. Una referencia ambigua exige intervención del usuario. Una propuesta con revisión antigua se rechaza.
- Por cada tipo comprobar esquema y ejecución en `tests/ChatChecks.swift` y `tests/mcp_stdio.py`. Recompilar el helper antes de probarlo. Confirmar que cancelar no cambia la revisión y que aprobar permite deshacer el lote.
- Comprobar el catálogo anterior completo. La base observada sumaría 62 tipos tras añadir estos diez si el catálogo de la fase 28 permanece igual. Calcular la cobertura desde la base real.

## 7. Integración, pruebas y cierre

### Protocolo de ORQ

1. Leer las instrucciones locales, comprobar `git status --short`, `git worktree list` y la revisión base. Preservar las modificaciones locales, incluidas las bajas de ejemplos presentes al planificar. Usar copias de prueba independientes.
2. Reservar una carpeta por agente fuera de iCloud y ramas locales `fase29/<tarea>-<tema>`. Crear cada rama desde la base aprobada de su entrega. Usar `integracion/29-E1` a `integracion/29-E6` para la integración correspondiente.
3. ORQ controla el encabezado C, CMake, el modelo, los puntos de entrada de la app, automatización, catálogo y README. Cederlos por escrito a un solo agente por turno. En E5 separar los archivos C++ de barrido y transición. Si cambia una firma, sincronizar a los consumidores antes de continuar.
4. Revisar cada cambio y su informe. Integrar primero motor y tipos, después referencias, inspector y catálogo. QA recibe el commit integrado y los criterios. Una corrección invalida el dictamen anterior y exige repetir las pruebas afectadas y la suite completa.
5. Solo integrar en `main` local con QA aprobado. Registrar omitidos y bloqueos. Si el mismo defecto se repite en dos validaciones, escalarlo según el plan maestro. No publicar, cerrar la app del usuario ni usar sus cuentas personales.

### Verificación reproducible

Ejecutar en la carpeta de integración con pantalla desbloqueada. El script compila la aplicación y ejecuta CTest. Verificar que el registro incluya el intercambio real con el helper de pruebas.

```sh
swift build --package-path mcp --scratch-path build/mcp
export PATH="/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin:$PATH"
OTRIFORM_TEST_CODEX=1 scripts/build-app.sh --test
codesign --verify --deep --strict --verbose build/Otriform.app
```

Comprobar además los marcos de pila de Swift mediante `python3 tests/async_frames.py` seguido de las rutas de los ejecutables arm64 con símbolos de la app, helper y pruebas. Capturar el ejecutable temporal de pruebas antes de la limpieza del script, o recompilarlo con las mismas opciones en la carpeta de QA. Registrar por separado errores de medición y accesos fuera de marco. No conservar un `SIMD3<Double>` local a través de una suspensión si el compilador presenta el defecto descrito en el plan maestro.

- **Geometría.** Usar valores analíticos sin redondear. Para los ejemplos prismáticos y de desmoldeo exigir error absoluto ≤ 0,001 mm en cotas y relativo ≤ 10⁻⁶ en volumen. En el redondeo por secciones admitir 0,01 mm de error radial. Registrar tolerancias de curvas antes de implementar y respetar cualquier umbral anterior más estricto.
- **Regresión.** Comparar evaluación incremental y completa, dimensiones, volumen, número de cuerpos y referencias. Validar archivos históricos disponibles, documentos con configuraciones, STEP de entrada y salida y guardado tras deshacer y rehacer. Incluir el defecto histórico de 27-E1.
- **Interfaz.** Probar menú, selección, edición de un paso anterior, cancelar, aplicar, reparar, guardar y reabrir. Repetir con teclado y VoiceOver. Probar exportación STEP en otro CAD y anotar aplicación y versión.
- **Rendimiento.** Medir mediana y máximo de cinco ejecuciones tras calentamiento en el mismo equipo. Registrar memoria máxima, latencia de vista previa y pasos recalculados en patrones de 2, 32 y 128 instancias y en un historial de 512 pasos. Comparar con E0 o con la primera entrega que admita el caso.
- **Caso de cierre.** Modelar una carcasa con desmoldeo, nervadura, chaflán, redondeo y patrón de agujeros. Añadir un conducto por barrido libre y una transición guiada como cuerpos separados. Cambiar una dimensión de la base, suprimir y reactivar la semilla, cambiar de configuración y reparar una referencia eliminada. Comparar tras reabrir y exportar.
- **Dictamen.** QA marca cada criterio como aprobado, fallido u omitido con causa y evidencia. Una prueba obligatoria omitida impide cerrar la entrega. QA no modifica la implementación ni relaja tolerancias para conseguir un resultado favorable.

### Documentación y reanudación

**Ficha por entrega.** Registrar en el informe la base y el hash candidato, versiones de Swift y OCCT, máquina, comandos y códigos de salida. Para cada prueba indicar entrada, resultado esperado, valor observado, unidad, tolerancia y estado. Adjuntar el mínimo documento reproducible de cada fallo sin incluir documentos personales.

| Si ocurre | Responsable y acción |
|---|---|
| El fallo se reproduce en la base | QA lo documenta como heredado. ORQ bloquea los casos que necesitan esa capacidad y permite continuar el trabajo independiente. |
| Se pierde una referencia o cambia silenciosamente de cara | QA bloquea la entrega. B identifica la diferencia de nombres y A comprueba la procedencia. Añadir el caso al conjunto de regresión. |
| El ayudante anuncia una operación que la app rechaza por esquema | L verifica el catálogo compartido y el binario empaquetado. Repetir descubrimiento, propuesta, aprobación y descarte. |
| Una prueba de interfaz no se pudo ejecutar | Mantener abierto el criterio e indicar el entorno requerido y el recorrido exacto para reanudarlo. |
| QA rechaza el candidato | Conservar la última base aprobada. Devolver al autor, integrar el arreglo en un commit nuevo y repetir QA. |

ORQ actualizará este tablero y el plan maestro por entrega. Al cerrar, publicar solo en el repositorio local la guía de uso en `docs/Modelado-solidos.md`, los dictámenes en `docs/FASE-29-QA.md` y las mediciones en `docs/FASE-29-RENDIMIENTO.md`.

| Fecha | Base o commit integrado | Tareas y resultado | Pendientes | Siguiente |
|---|---|---|---|---|
| 31/12/2026 | `b520d7f` | Plan inicial redactado. Sin ejecución de la fase | Confirmar base y dependencias de la 28 | 29.00 |
| 31/12/2026 | `b520d7f` | 29.01 y contratos de E1 | Línea base en curso; mediciones de referencia de QA | 29.03 y 29.04 |
| 01/01/2027 | `5712855` | Revisión de planificación por geometría, modelo y QA. Actualizados encargos y reserva de versión | E1 sigue en `b520d7f`. Sin compilar ni validar una base nueva | 29.00 y revalidación de 29.01–02 |
| 01/01/2027 | `49bb0cf` | 29.00 y 29.03 a 29.07. Suite completa aprobada; dictamen no independiente | En `main` local. Faltan las pruebas a mano | 29.08 |
| 01/01/2027 | `7a70a3a` | 29.08 a 29.12. Suite completa aprobada; dictamen no independiente | En `main` local. Faltan las pruebas a mano | 29.13 |
| 01/01/2027 | `2c2592a` | 29.13 a 29.17. Suite completa aprobada; dictamen no independiente | En `main` local. Faltan las pruebas a mano | 29.18 |
| 01/01/2027 | `9f184ee` | 29.18 a 29.22. Suite completa aprobada; dictamen no independiente | En `main` local. Faltan las pruebas a mano y el dictamen de 28.25 | 29.23 |
| 01/01/2027 | `cadd0c7` | 29.23 a 29.27. Suite completa aprobada; dictamen no independiente | En `main` local. Faltan las pruebas a mano y el dictamen de 28.25 | 29.28 |
| 01/01/2027 | `a545cff` | 29.28 a 29.30 en lo automatizado. 58 comprobaciones; dictamen no independiente | En `main` local. La fase sigue abierta | Pruebas a mano |

**Encargo de inicio para una nueva sesión**

> Actúa como ORQ de Otriform. Lee README-INTEGRACION.md, README-FASE-28.md y README-FASE-29.md. Retoma la primera tarea pendiente con dependencias satisfechas. Registra la base y los contratos antes de delegar. Usa dos especialistas de desarrollo y QA independiente como máximo junto a ORQ. Integra cada entrega en una rama local y valida el commit exacto. Conserva el trabajo existente, documenta los bloqueos y no publiques cambios.
