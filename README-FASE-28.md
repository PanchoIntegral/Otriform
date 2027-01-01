# Otriform — Plan maestro de integración multiagente
## Fase 28 · Sketcher profesional

**Objetivo general:** transformar el editor de bocetos de Otriform en un sistema paramétrico profesional con restricciones simultáneas, geometría de construcción, múltiples contornos, proyecciones asociativas, splines y trayectorias tridimensionales.

La fase se dividirá en cinco entregas funcionales y una entrega final de validación. Cada entrega deberá poder compilarse, probarse y utilizarse independientemente.

---

## 1. Organización de los agentes

Se reutilizará la estructura de agentes definida en `README-INTEGRACION.md`, con responsabilidades especializadas y validación independiente.

| Agente | Especialidad | Responsabilidad |
|---|---|---|
| **ORQ** | Orquestador | Arquitectura, contratos, delegación, revisión e integración |
| **A** | Geometría C++ | Open CASCADE, curvas, contornos y barridos |
| **B** | Motor paramétrico | Persistencia, referencias, dependencias y regeneración |
| **C** | Sketcher | Solucionador matemático, restricciones y entidades |
| **K** | Interfaz | SwiftUI, Metal, herramientas y experiencia de usuario |
| **L** | Inteligencia artificial | Compatibilidad del asistente y MCP |
| **M** | Rendimiento | Mediciones, optimización y consumo de memoria |
| **QA** | Calidad independiente | Pruebas, regresiones y aceptación |

### Distribución de trabajo

Se utilizarán hasta cuatro agentes simultáneos.

```text
                   ORQ
              Orquestador
                   │
       ┌───────────┼───────────┐
       │           │           │
  Desarrollo  Desarrollo      QA
   Agente 1    Agente 2    Independiente
       │           │           │
       └───────────┼───────────┘
                   │
             Integración
                   │
          Validación completa
                   │
           Siguiente entrega
```

Los especialistas rotarán según las necesidades de cada entrega. QA nunca será responsable de implementar la funcionalidad que valida.

---

## 2. Tablero maestro de tareas

| ID | Tarea | Agente | Dependencia | Estado |
|---|---|---|---|---|
| 28.00 | Auditoría y contratos de arquitectura | ORQ | 27-E1 | 🟢 |
| 28.01 | Pruebas de referencia del solucionador | QA | 28.00 | 🟢 |
| 28.02 | Solucionador simultáneo | C | 28.00 | 🟢 |
| 28.03 | Modelo de restricciones y persistencia | B | 28.00 | 🟢 |
| 28.04 | Diagnóstico y edición interactiva | K | 28.02–03 | 🟢 |
| 28.05 | Validación de restricciones | QA | 28.04 | 🟣 |
| 28.06 | Geometría de construcción | C | 28.05 | 🟢 |
| 28.07 | Motor de múltiples contornos | A | 28.05 | 🟢 |
| 28.08 | Editor de contornos y regiones | K | 28.06–07 | 🟢 |
| 28.09 | Integración de perfiles con operaciones | B | 28.06–07 | 🟢 |
| 28.10 | Validación de perfiles | QA | 28.08–09 | 🟣 |
| 28.11 | Proyección geométrica | A | 28.10 | 🟢 |
| 28.12 | Referencias asociativas | B | 28.10 | 🟢 |
| 28.13 | Herramientas de proyección | K | 28.11–12 | 🟢 |
| 28.14 | Integración con restricciones | C | 28.11–12 | 🟢 |
| 28.15 | Validación de proyecciones | QA | 28.13–14 | 🟣 |
| 28.16 | Motor de splines | A | 28.15 | 🟢 |
| 28.17 | Continuidad y restricciones de curvas | C | 28.15 | 🟢 |
| 28.18 | Editor interactivo de splines | K | 28.16–17 | 🟢 |
| 28.19 | Persistencia y regeneración de curvas | B | 28.16–17 | 🟢 |
| 28.20 | Validación de splines | QA | 28.18–19 | 🟣 |
| 28.21 | Trayectorias tridimensionales | C | 28.20 | 🟢 |
| 28.22 | Barrido circular 3D | A | 28.20 | 🟢 |
| 28.23 | Editor tridimensional | K | 28.21–22 | 🟢 |
| 28.24 | Regeneración y dependencias 3D | B | 28.21–22 | 🟢 |
| 28.25 | Validación de trayectorias | QA | 28.23–24 | 🟣 |
| 28.26 | Compatibilidad final de IA y MCP | L | 28.25 | 🟢 |
| 28.27 | Rendimiento y estabilidad | M | 28.25 | 🟢 |
| 28.28 | Validación integral de la fase | QA | 28.26–27 | 🟣 |
| 28.29 | Documentación y cierre | ORQ | 28.28 | 🟣 |

**Total: 30 tareas distribuidas en seis entregas.**

---

## 3. Arquitectura compartida

Antes del desarrollo paralelo, ORQ establecerá los contratos que utilizarán todos los agentes.

```text
Editor SwiftUI / Visor Metal
             │
             ▼
     Modelo de boceto
             │
     ┌───────┴────────┐
     ▼                ▼
 Solucionador     Referencias
 matemático       persistentes
     │                │
     └───────┬────────┘
             ▼
     Geometría resuelta
             │
             ▼
       Open CASCADE
             │
             ▼
   Operaciones del sólido
             │
             ▼
  Historial y regeneración
```

### 3.1. Modelo de datos

Evolucionar el modelo actual de `PolygonSketch` mediante entidades identificadas por UUID.

| Tipo propuesto | Función |
|---|---|
| `SketchEntity` | Entidad geométrica identificable |
| `SketchConstraint` | Restricción entre entidades |
| `SketchContour` | Conjunto ordenado de segmentos |
| `SketchRegion` | Región cerrada con sus contornos interiores |
| `SketchProjection` | Referencia a geometría externa |
| `SketchSpline` | Curva y puntos de control |
| `SketchPath3D` | Trayectoria tridimensional |
| `SketchSolveResult` | Geometría resuelta y diagnóstico |

Los nuevos tipos se introducirán conforme se necesiten en cada entrega.

### 3.2. Reglas de implementación

- Mantener Swift como responsable del modelo paramétrico y de las restricciones.
- Utilizar Open CASCADE para la geometría exacta y las operaciones topológicas.
- Reservar Metal para representación, selección e interacción.
- Utilizar identificadores persistentes para entidades y restricciones.
- Separar los datos guardados de las estructuras temporales del solucionador.
- Evitar dependencias externas nuevas.
- Preservar los mecanismos de deshacer, rehacer y regeneración incremental.
- Validar cada edición antes de sustituir el último estado válido.

### 3.3. Compatibilidad documental

La versión actual del documento es la 11.

La primera entrega que persista restricciones nuevas introducirá la versión 12. Las siguientes introducirán versiones sucesivas cuando incorporen información que las versiones anteriores no puedan conservar.

La migración deberá:

- Abrir documentos históricos compatibles.
- Conservar los identificadores existentes.
- Mantener dimensiones, posiciones y referencias.
- Transformar las reglas antiguas sin alterar la geometría.
- Evitar que una versión antigua sobrescriba silenciosamente información nueva.
- Conservar el documento original hasta que el usuario decida guardar.

---

# 4. Entrega 28-E1 — Solucionador profesional

**Tareas 28.00 a 28.05**

**Responsables:** ORQ, C, B, K y QA.

### Agente C — Solucionador matemático

Reutilizar el método Levenberg-Marquardt y el análisis de rango del Jacobiano existentes en `app/ConstraintSolver.swift`.

Unificar la resolución geométrica con el diagnóstico de grados de libertad.

Implementar las siguientes restricciones:

| Restricción | Comportamiento |
|---|---|
| Coincidencia | Dos puntos comparten posición |
| Horizontal | Dos puntos comparten coordenada vertical |
| Vertical | Dos puntos comparten coordenada horizontal |
| Paralelismo | Dos segmentos mantienen direcciones paralelas |
| Perpendicularidad | Dos segmentos mantienen 90° |
| Tangencia | Dos entidades comparten dirección tangente en su unión |
| Igualdad | Dos longitudes o radios coinciden |
| Concentricidad | Dos círculos o arcos comparten centro |
| Simetría | Dos puntos son simétricos respecto a una recta |
| Distancia | Separación dimensional constante |
| Ángulo | Orientación relativa determinada |
| Radio | Radio constante |
| Diámetro | Diámetro constante |
| Punto fijo | Coordenadas bloqueadas |
| Rigidez | Longitud y dirección conservadas |

El solucionador deberá distinguir entre restricciones redundantes, incompatibles y problemas numéricos de convergencia.

Durante el arrastre, la posición solicitada será un objetivo temporal. Las restricciones permanentes tendrán prioridad.

### Agente B — Persistencia

- Incorporar restricciones con identificadores estables.
- Migrar los perfiles existentes.
- Conservar referencias a vértices y huecos.
- Integrar las cotas con las variables y ecuaciones de la fase 27.
- Rechazar referencias inexistentes y dependencias circulares.

### Agente K — Interfaz

Añadir un panel de restricciones con diagnóstico actualizado.

| Estado | Color | Indicador |
|---|---|---|
| Subdefinido | Azul | Grados de libertad pendientes |
| Completamente definido | Verde | Candado |
| Redundante | Naranja | Advertencia |
| Incompatible | Rojo | Error |
| Geometría externa | Morado | Referencia vinculada |

Cada estado tendrá texto e indicadores accesibles, además del color.

### Criterios de aceptación

| Prueba | Resultado |
|---|---|
| Rectángulo libre | 8 grados de libertad |
| Dos horizontales y dos verticales | 4 grados |
| Una esquina fija | 2 grados |
| Ancho y altura determinados | 0 grados |
| Restricción redundante | 0 grados y advertencia |
| Círculo libre | 3 grados |
| Círculo completamente fijado | 0 grados |
| Dos círculos concéntricos libres | 4 grados |
| Restricción contradictoria | Conservación del último estado válido |
| Perfil de 128 vértices | Resolución y rendimiento registrados |

**Resultado de la entrega:** bocetos paramétricos con restricciones simultáneas y diagnóstico coherente.

---

# 5. Entrega 28-E2 — Geometría de construcción y múltiples contornos

**Tareas 28.06 a 28.10**

**Responsables:** C, A, K, B y QA.

### Agente C — Geometría auxiliar

Implementar:

- Líneas de construcción.
- Puntos auxiliares.
- Ejes de simetría.
- Círculos de construcción.
- Conversión entre geometría normal y auxiliar.
- Restricciones entre entidades auxiliares y normales.

La geometría auxiliar participará en el solucionador y quedará excluida de la generación de sólidos.

### Agente A — Motor geométrico

Ampliar el contrato actual de Open CASCADE, que admite un contorno principal con huecos circulares.

Incorporar:

- Contornos exteriores independientes.
- Contornos interiores arbitrarios.
- Regiones anidadas.
- Clasificación de regiones según profundidad de anidamiento.
- Detección de autointersecciones.
- Detección de contornos abiertos, coincidentes o tangentes entre sí.

Mantener los puntos de entrada anteriores para los perfiles históricos.

### Agentes K y B — Editor y operaciones

Permitir que el usuario seleccione una o varias regiones identificadas de forma persistente.

Integrar las regiones con extrusión, extrusión bidireccional, revolución, corte y relieve.

Las regiones desconectadas generarán cuerpos independientes cuando la operación lo permita. Las operaciones que requieran una única región deberán solicitar una selección explícita.

### Criterios de aceptación

| Prueba | Resultado esperado |
|---|---|
| Rectángulo de 100 × 60 mm | Área de 6000 mm² |
| Hueco rectangular de 40 × 20 mm | Área restante de 5200 mm² |
| Extrusión de 10 mm | Volumen de 52 000 mm³ |
| Dos regiones exteriores separadas | Dos cuerpos independientes |
| Línea de construcción atravesando un perfil | Volumen sin cambios |
| Contorno autointersectado | Rechazo con diagnóstico |
| Eliminación de una región utilizada | Operación dependiente detenida y reparable |

**Resultado de la entrega:** perfiles complejos y selección de regiones para generar sólidos.

---

# 6. Entrega 28-E3 — Proyección asociativa

**Tareas 28.11 a 28.15**

**Responsables:** A, B, K, C y QA.

### Agente A — Proyección geométrica

Implementar proyección ortogonal sobre el plano del boceto de:

- Vértices.
- Aristas rectas.
- Circunferencias y arcos.
- Límites de caras.
- Curvas admitidas por el motor.

Conservar la representación geométrica exacta siempre que sea compatible. Las proyecciones degeneradas o no admitidas deberán informar de su limitación.

### Agente B — Asociatividad

Reutilizar las referencias persistentes de la fase 27.

Cada proyección conservará:

- Identificador del cuerpo de origen.
- Referencia persistente de la entidad.
- Plano de destino.
- Identificador de la entidad proyectada.
- Estado de resolución.

Registrar la dependencia en `StepGraph` y regenerar únicamente los bocetos afectados.

Si la referencia desaparece o se vuelve ambigua, detener los pasos dependientes y solicitar reparación manual.

### Agentes K y C — Interacción y restricciones

Añadir las herramientas:

- Proyectar geometría.
- Proyectar contorno de cara.
- Reasignar referencia.
- Desvincular proyección.

Las entidades proyectadas serán de solo lectura mientras permanezcan vinculadas. Podrán utilizarse como referencia para cotas, coincidencias y restricciones.

### Criterios de aceptación

1. Crear una placa de 100 × 60 mm.
2. Proyectar una arista en otro boceto.
3. Restringir un agujero a 10 mm de esa arista.
4. Cambiar el ancho de la placa a 150 mm.
5. Comprobar que el agujero conserva los 10 mm de separación.
6. Eliminar la arista original.
7. Confirmar que se identifica la referencia perdida.
8. Reparar la referencia y comprobar la regeneración.

**Resultado de la entrega:** bocetos vinculados al historial y a la geometría de otras operaciones.

---

# 7. Entrega 28-E4 — Splines y continuidad

**Tareas 28.16 a 28.20**

**Responsables:** A, C, K, B y QA.

### Agente A — Motor de curvas

Utilizar las capacidades B-Spline de Open CASCADE.

Implementar:

- Splines cúbicas por puntos de control.
- Splines interpoladas.
- Curvas abiertas y cerradas.
- Evaluación de posición, tangente y curvatura.
- Integración con perfiles cerrados y trayectorias abiertas.

La representación exacta se conservará en el modelo. El muestreo de puntos se utilizará únicamente para visualización y selección.

### Agente C — Continuidad

| Nivel | Comportamiento |
|---|---|
| G0 | Los extremos coinciden |
| G1 | Las curvas comparten dirección tangente |
| G2 | Las curvas mantienen continuidad de curvatura |

Permitir continuidad entre splines y otras curvas compatibles. Rechazar condiciones imposibles o degeneradas conservando la última solución válida.

### Agente K — Herramientas visuales

- Creación mediante clics.
- Edición de puntos de control.
- Manipuladores de tangencia.
- Inserción y eliminación de puntos.
- Polígono de control.
- Visualización opcional del peine de curvatura.

### Agente B — Persistencia

Conservar el grado, los puntos de control, los nudos, las condiciones de continuidad y los identificadores de las entidades.

### Criterios de aceptación

- Una spline interpolada pasa por los puntos solicitados dentro de la tolerancia del motor.
- Las uniones G0, G1 y G2 se verifican numéricamente.
- Un perfil cerrado con splines puede extruirse.
- Un cambio en un punto de control regenera las operaciones dependientes.
- Guardar y reabrir conserva la curva y sus restricciones.

**Resultado de la entrega:** modelado de perfiles curvos y preparación para la futura fase de superficies.

---

# 8. Entrega 28-E5 — Bocetos y trayectorias 3D

**Tareas 28.21 a 28.25**

**Responsables:** C, A, K, B y QA.

El alcance acordado comprende trayectorias tridimensionales editables con rectas y splines, preparadas para barrido circular.

### Agente C — Modelo tridimensional

Implementar:

- Puntos definidos mediante coordenadas X, Y y Z.
- Segmentos rectos.
- Splines tridimensionales.
- Trayectorias abiertas.
- Uniones coincidentes y tangentes.
- Edición de posiciones y puntos de control.

El solucionador espacial general de restricciones queda reservado para una ampliación posterior.

### Agente A — Barrido circular

Ampliar el barrido plano actual para aceptar trayectorias tridimensionales exactas.

Validar:

- Continuidad de la trayectoria.
- Radio positivo.
- Ausencia de segmentos degenerados.
- Intersecciones del barrido consigo mismo.
- Validez topológica del sólido resultante.
- Cierre y volumen positivo.

### Agente K — Editor 3D

Incorporar:

- Herramienta de trayectoria 3D.
- Manipulador XYZ.
- Entrada numérica de coordenadas.
- Selección de planos XY, XZ y YZ.
- Ajuste a puntos existentes.
- Vista previa del barrido.
- Cancelación, aplicación y deshacer.

### Agente B — Integración

Registrar las trayectorias como operaciones persistentes del historial. Mantener la compatibilidad con los barridos planos existentes.

### Criterios de aceptación

| Prueba | Resultado |
|---|---|
| Trayectoria recta de 100 mm y radio de 5 mm | Volumen de 7853.9816 mm³ |
| Trayectoria espacial con spline | Sólido válido |
| Modificación del punto intermedio | Regeneración del barrido |
| Segmento de longitud cero | Rechazo |
| Radio que produce autointersección | Rechazo con diagnóstico |
| Guardar y reabrir | Trayectoria y sólido conservados |

**Resultado de la entrega:** capacidad de diseñar recorridos espaciales para tuberías, cables y componentes similares.

---

# 9. Entrega 28-E6 — Integración, rendimiento y cierre

**Tareas 28.26 a 28.29**

**Responsables:** L, M, QA y ORQ.

### Agente L — Compatibilidad del asistente y MCP

Revisar la compatibilidad de las 52 operaciones existentes.

El asistente deberá conocer:

- Estado de definición del boceto.
- Grados de libertad.
- Restricciones conflictivas.
- Entidades proyectadas y referencias perdidas.
- Número de regiones.
- Presencia de splines.
- Tipo de trayectoria.

Las operaciones existentes que puedan destruir restricciones, contornos o curvas deberán rechazarse con una explicación.

Mantener la vista previa, aprobación y control de revisión documental.

Según el alcance acordado, la creación y edición completa de las nuevas entidades mediante IA quedará para una ampliación posterior.

### Agente M — Rendimiento

Registrar tiempos con el mismo equipo y configuración antes y después de cada optimización.

| Escenario | Medición |
|---|---|
| 32 vértices | Resolución y arrastre |
| 64 vértices | Resolución y arrastre |
| 128 vértices | Resolución, diagnóstico y conflictos |
| 32 huecos | Edición y regeneración |
| Múltiples contornos | Clasificación y extrusión |
| Splines | Evaluación y representación |
| Trayectorias 3D | Barrido y actualización |
| Historial largo | Tiempo y memoria de regeneración |

Objetivos iniciales para interacción en el equipo de referencia:

- Arrastre habitual con actualización visual en menos de 33 ms.
- Diagnóstico habitual en menos de 100 ms.
- Evitar bloqueos del hilo principal durante cálculos complejos.
- Cancelar resultados obsoletos cuando el usuario siga editando.
- Investigar regresiones superiores al 20 % respecto a la línea base.

Los incumplimientos deberán quedar medidos y documentados antes del cierre.

### Agente QA — Validación integral

Comprobar:

- Documentos históricos disponibles.
- Migración y persistencia.
- Restricciones válidas, redundantes e incompatibles.
- Operaciones dependientes.
- Regeneración incremental frente a regeneración completa.
- Deshacer y rehacer.
- Restauración tras errores.
- Compatibilidad con archivos STEP.
- Asistente y MCP.
- Interacción mediante ratón, teclado y VoiceOver.
- Rendimiento y estabilidad.

Incluir el recorrido pendiente de 27.12 para comprobar que la fase 28 conserva el comportamiento del motor paramétrico.

---

## 10. Calendario de ejecución multiagente

Los turnos representan dependencias de trabajo. El siguiente turno comenzará cuando estén disponibles los contratos y entregables necesarios.

| Turno | Desarrollo 1 | Desarrollo 2 | QA | ORQ |
|---|---|---|---|---|
| 0 | C · Auditoría matemática | B · Auditoría documental | Línea base | Contratos |
| 1 | C · Solucionador | B · Persistencia | Casos matemáticos | Revisión |
| 2 | K · Interfaz | C · Integración interactiva | 28-E1 | Integrar E1 |
| 3 | C · Construcción | A · Contornos | Pruebas geométricas | Contratos |
| 4 | K · Regiones | B · Operaciones | 28-E2 | Integrar E2 |
| 5 | A · Proyección | B · Referencias | Casos asociativos | Revisión |
| 6 | K · Herramientas | C · Restricciones | 28-E3 | Integrar E3 |
| 7 | A · Splines | C · Continuidad | Casos de curvas | Contratos |
| 8 | K · Editor de curvas | B · Persistencia | 28-E4 | Integrar E4 |
| 9 | C · Trayectorias | A · Barrido 3D | Casos espaciales | Revisión |
| 10 | K · Editor 3D | B · Regeneración | 28-E5 | Integrar E5 |
| 11 | L · IA y MCP | M · Rendimiento | Regresiones | Integración final |
| 12 | Correcciones asignadas | Correcciones asignadas | 28-E6 | Cierre |

QA podrá preparar pruebas mientras los desarrolladores trabajan. La aprobación definitiva se realizará sobre el commit exacto de integración.

---

## 11. Propiedad de archivos y prevención de conflictos

### Archivos por especialidad

| Agente | Archivos o módulos |
|---|---|
| A | `engine/src/profiles.cpp` y nuevas fuentes geométricas |
| B | `app/StepGraph.swift`, referencias y persistencia |
| C | `app/ConstraintSolver.swift`, `app/PolygonSketch.swift` y modelos del boceto |
| K | `app/PolygonEditor.swift`, `app/SketchCanvas.swift` y vistas nuevas |
| L | `app/ChatDesign.swift` y helper MCP |
| M | Pruebas de rendimiento y módulos autorizados según mediciones |
| QA | `tests/` y `engine/tests/` |

### Archivos compartidos

Quedarán bajo control exclusivo de ORQ, salvo cesión explícita por turno:

- `app/Model.swift`
- `app/Otriform.swift`
- `app/Automation.swift`
- `app/OperationCatalog.swift`
- `engine/include/otriform.h`
- `engine/src/internal.hpp`
- `engine/CMakeLists.txt`
- `scripts/build-app.sh`
- Los README y tableros de integración.

Ningún agente modificará simultáneamente el mismo archivo compartido.

---

## 12. Estrategia de ramas e integración

Cada agente trabajará en una carpeta independiente mediante Git worktrees.

```text
main
 └── integracion/28-E1
      ├── fase28/28.02-solucionador
      ├── fase28/28.03-persistencia
      ├── fase28/28.04-editor
      └── fase28/28.05-qa
```

Repetir la estructura para las seis entregas.

### Protocolo de integración

1. ORQ registra el commit base y los contratos.
2. Se crean las ramas y carpetas independientes.
3. Cada especialista desarrolla únicamente su encargo.
4. Cada especialista ejecuta sus pruebas y entrega un informe.
5. ORQ revisa los cambios completos.
6. ORQ integra las ramas una por una.
7. QA valida el commit integrado.
8. Los fallos regresan al especialista correspondiente.
9. La entrega aprobada se incorpora a `main` local.
10. ORQ actualiza el tablero y habilita la siguiente entrega.

No se publicarán cambios en GitHub sin autorización.

Se conservarán los cambios locales existentes, incluidas las eliminaciones detectadas de `Placa-configurable.otriform` y `Transmision.otriform`. Las pruebas utilizarán copias independientes.

---

## 13. Protocolo obligatorio de pruebas

Cada entrega deberá ejecutar los siguientes comandos en su carpeta de integración.

### Motor geométrico

```bash
cmake -S engine -B build/engine \
  -DCMAKE_PREFIX_PATH="$(brew --prefix opencascade)" \
  -DBUILD_TESTING=ON

cmake --build build/engine --parallel

ctest --test-dir build/engine --output-on-failure
```

### Helper MCP

```bash
swift build --package-path mcp --scratch-path build/mcp
```

### Aplicación completa

```bash
scripts/build-app.sh --test
```

### Integración y firma

```bash
export PATH="/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin:$PATH"

OTRIFORM_TEST_CODEX=1 scripts/build-app.sh --test

codesign --verify --deep --strict --verbose build/Otriform.app
```

### Condiciones para aprobar una entrega

- [ ] Compilación correcta.
- [ ] Pruebas geométricas aprobadas.
- [ ] Pruebas Swift aprobadas.
- [ ] Pruebas MCP aprobadas.
- [ ] Compatibilidad con documentos anteriores.
- [ ] Dimensiones y volúmenes comprobados.
- [ ] Guardado y reapertura verificados.
- [ ] Deshacer y rehacer verificados.
- [ ] Interfaz y accesibilidad comprobadas.
- [ ] Rendimiento registrado.
- [ ] Informe independiente de QA.
- [ ] Documentación actualizada.

Las pruebas bloqueadas u omitidas deberán aparecer expresamente en el informe. Las pruebas obligatorias pendientes impedirán declarar cerrada la entrega.

---

## 14. Documentación prevista

ORQ mantendrá los siguientes documentos durante la ejecución:

| Documento | Contenido |
|---|---|
| `README-FASE-28.md` | Plan maestro, tablero, encargos y registro de sesiones |
| `README-INTEGRACION.md` | Estado general de integración |
| `README.md` | Funcionalidades disponibles para el usuario |
| `docs/Sketcher.md` | Guía de restricciones y herramientas |
| `docs/FASE-28-QA.md` | Resultados de aceptación y regresiones |
| `docs/FASE-28-RENDIMIENTO.md` | Mediciones y comparativas |

Cada sesión registrará el trabajo completado, los commits, los fallos encontrados, las pruebas realizadas y la siguiente tarea disponible.

Esto permitirá retomar el desarrollo desde otra sesión sin depender de la memoria de la conversación.

---

## 15. Instrucción de inicio para el orquestador

> Actúa como orquestador de la fase 28 de Otriform. Lee las instrucciones del repositorio, README.md, README-INTEGRACION.md y el plan completo de la fase 28. Utiliza la habilidad ponytail en modo full.
>
> Comienza por la tarea 28.00. Comprueba el estado del repositorio, registra la línea base y define los contratos compartidos. Despliega dos agentes de desarrollo y un agente independiente de QA como máximo, además del orquestador.
>
> Distribuye el trabajo en carpetas y ramas independientes. Conserva todos los cambios existentes. Integra cada entrega únicamente después de la revisión y aprobación de QA.
>
> Continúa automáticamente con las tareas disponibles hasta completar las seis entregas. Documenta los resultados y los bloqueos. No publiques cambios, no utilices credenciales personales y no declares aprobadas pruebas que no se hayan ejecutado.
>
> Mantén la compatibilidad documental, el historial paramétrico, las referencias persistentes, la regeneración incremental y la aprobación de propuestas de IA.
>
> El objetivo final es entregar un Sketcher profesional completamente integrado en Otriform.

---

## 16. Resultado final esperado

Al completar la fase 28, Otriform deberá disponer de:

- **Solucionador paramétrico simultáneo.**
- **15 tipos de restricciones geométricas y dimensionales.**
- **Diagnóstico de grados de libertad.**
- **Geometría de construcción.**
- **Múltiples contornos y regiones seleccionables.**
- **Proyecciones asociativas.**
- **Splines con continuidad geométrica.**
- **Trayectorias tridimensionales.**
- **Barridos circulares 3D.**
- **Integración con variables, configuraciones e historial.**
- **Compatibilidad con el asistente y MCP.**
- **Pruebas automatizadas y documentación de usuario.**

La siguiente etapa será la **fase 29 — Modelado avanzado de sólidos**, aprovechando las capacidades geométricas incorporadas durante esta fase.

---

## Contratos vigentes (28.00, fijados por ORQ)

Base: `main` en `f0e6160`. Línea base del 31/12/2026: `swift build` del MCP y `scripts/build-app.sh --test`, código 0 (sin `OTRIFORM_TEST_CODEX`).

**Modelo E1.** `SketchConstraint` y `PolygonSketch.constraints` en `app/PolygonSketch.swift`. No se crean entidades nuevas: un punto es un vértice, un segmento se nombra por el vértice donde empieza y un círculo es un hueco (`openingIDs`).

| Tipo | `refs` | `value` |
|---|---|---|
| coincident, horizontal, vertical | punto, punto | — |
| parallel, perpendicular | segmento, segmento | — |
| tangent | segmento, segmento o círculo | — |
| equal | dos segmentos o dos círculos | — |
| concentric | dos círculos o arcos | — |
| symmetric | punto, punto, segmento eje | — |
| distance | punto, punto | mm |
| angle | segmento, segmento | grados, -180 a 180 |
| radius, diameter | círculo o arco | mm |
| fixed | punto o círculo | — |
| rigid | segmento | — |

El centro de un círculo sirve como punto.

**Solucionador.** `solveRelations()` y `diagnose()` conservan su firma. Nuevo: `move(_:to:)` sigue igual para quien lo llama; el punto arrastrado es un objetivo temporal. `SketchDiagnosis` solo gana campos con valor por defecto: `redundant: [UUID]`, `incompatible: [UUID]`, `converged: Bool`.

**Compatibilidad.** `rule`, `lockedLength` y `fixed` se conservan y el solucionador los trata como restricciones implícitas: los documentos antiguos no se reescriben.

**Documento.** Versión 12. Una cota con fórmula usa la clave `c.<UUID de la restricción>` en `Feature.formulas`.

**Modelo E2.** `SketchVertex.contour` (nil = contorno principal) y `.construction`; `PolygonSketch.constructionOpenings` y `mainContour`. Los vértices de un contorno van juntos y el principal primero; `next(i)` da la vuelta dentro de su contorno. Un contorno de construcción es abierto (1 punto = punto auxiliar, 2 = línea o eje). Un contorno normal adicional es cerrado, de 3 o más puntos; 128 vértices en total.

**Regiones.** Se clasifican por profundidad de anidamiento entre contornos normales y huecos normales: profundidad par = región, sus hijos directos = sus huecos. Una región se identifica por el `contour` de su borde (`mainID` el principal: `mainName`, o `mainContour` si nunca se ha perdido; un nombre no pasa a otro contorno) o el `openingID` si es un círculo. `Feature.regions: [UUID]?` en la operación; nil = la única región. Cada operación genera una región: al elegir varias, el editor crea una operación (y un cuerpo) por región. Perfil con varias regiones y sin selección: paso detenido. Región elegida que ya no existe: paso detenido y reparable.

**Motor.** `FXLoop`, `fx_regions`, `fx_validate_region`, `fx_extrude_region`, `fx_revolve_region`, `fx_relief_region` en `engine/include/otriform.h`. Los perfiles de un contorno con huecos circulares interiores siguen por las funciones antiguas, con los mismos nombres de cara.

**Modelo E3.** `PolygonSketch.projections: [SketchProjection]?` (cuerpo, arista o cara persistente, ids de las entidades escritas). Las entidades proyectadas nacen como construcción (una cadena cerrada repite su primer punto, como al convertir un contorno), son de solo lectura y el solucionador las trata como fijas; desvincular borra la entrada y deja la geometría. El cuerpo de origen es una entrada del paso del boceto (`StepGraph`), debe estar antes, y se vuelve a proyectar al regenerar. Referencia perdida o ambigua: el paso del boceto se detiene y se repara reasignando. Motor: `fx_project` en `otriform.h`.

**Identidad de lo proyectado.** `fx_project` indica por cada punto y círculo las aristas de las que sale (`FXSource`: la llega, la sale o solo la alcanza, recorriendo como la cara) y emite cada arco siempre en dos mitades. `SketchProjection.sources` guarda esas aristas como `EdgeReference` y `keys`, por entidad y punto, de cuáles sale; al regenerar se empareja por ellas, nunca por posición. Una arista sola se orienta con la cara de su primer lado (`fx_project` con `face` y `edge`). Si alguna arista no se resuelve, dos resultan la misma, o una entidad no tiene un único correspondiente, el paso se detiene. Únicos puntos sin identidad propia: los dos extremos de un círculo entero visto de canto, que son intercambiables. Reasignar es explícito y empareja por orden.

**Modelo E4.** `SketchVertex.spline: SketchSpline?` sustituye el lado que empieza en el vértice (excluye arco). Swift calcula polos, nudos y multiplicidades (interpolada o por puntos de control, grado 3 o menor si faltan polos) y el motor solo construye la curva (`FXSpline` dentro de `FXLoop`, `fx_sweep_curve`). Los perfiles con splines van por las funciones de región. Una curva cerrada son uno o más lados spline. Continuidad: G0 es el vértice compartido o `coincident`; G1 y G2 son restricciones nuevas `smooth` y `curvature` entre dos lados consecutivos. Los puntos de la spline son variables del solucionador. Proyectar splines queda fuera.

**Modelo E5.** `Operation.path3D(Path3D)` en `app/Path3D.swift`: puntos XYZ en mm (2 a 128), cada lado recto o spline (interpolada o por puntos de control, misma aritmética que `SketchSpline`, en 3D), abierta. La unión coincidente es el punto compartido; la tangente es una marca en el punto interior entre una recta y una spline o entre dos splines, que fija la derivada de la spline. `sweep(id, radio)` acepta un perfil plano (como antes, sin cambios) o una trayectoria 3D. Los planos XY, XZ y YZ son solo el plano de trabajo del editor. Sin restricciones espaciales ni fórmulas en coordenadas.

**Motor E5.** `fx_validate_path3(const FXPath3 *, FXError *)` y `fx_sweep3(const FXPath3 *, double radius, FXError *)`, con `typedef struct { const FXVector *points; size_t count; const FXSpline3 *splines; size_t splineCount; } FXPath3;` y `FXSpline3` igual que `FXSpline` con polos `FXVector`. Sección circular perpendicular al recorrido. Se rechaza con mensaje: radio no positivo, lado de longitud cero, barrido que se corta consigo mismo, sólido no válido o sin volumen. Un barrido con splines queda marcado como los de la E4 (sin vaciado, STEP comprobado).

**Documento.** Versión 16.

## Registro de sesiones

| Fecha | Commit | Hecho | Pruebas | Siguiente |
|---|---|---|---|---|
| 31/12/2026 | `f0e6160` | 28.00 | Línea base aprobada | 28.01 a 28.03 |
| 31/12/2026 | `749ad2c` | 28.01 a 28.03 integradas; se conservan reglas antiguas en reescrituras del asistente y el arrastre va al punto más cercano | Motor 2/2 y batería completa salvo `checkMetalSheet` (vista Metal vacía, falla igual en la base: probable pantalla bloqueada). Sin `OTRIFORM_TEST_CODEX` | 28.04 |
| 31/12/2026 | `1b1eac0` | QA devolvió E1 (F1–F6), corregidos, y la aprobó en la segunda validación (`62c561a`) | Todo salvo `checkMetalSheet` (pantalla bloqueada). Interfaz a mano, teclado y VoiceOver omitidos: **E1 no está cerrada** | 28.06 y 28.07. Observaciones abiertas en `docs/FASE-28-QA.md` |
| 31/12/2026 | `e62685c` | 28.06 a 28.09 integradas | Motor 2/2 y batería salvo `checkMetalSheet` | QA 28.10. Límite: un círculo como borde no admite huecos poligonales |
| 31/12/2026 | `6985ee6` | QA devolvió E2 (3 fallos), corregidos y aprobada (`5c0462a`). `checkMetalSheet` ya pasa | Suite completa con Codex, codesign, marcos de pila y 46 documentos antiguos | **E1 y E2 sin cerrar: falta la interfaz a mano y VoiceOver.** Sigue 28.11 y 28.12 |
| 31/12/2026 | `5fd1eab` | 28.11 a 28.14 integradas | Suite con cada rama | QA 28.15. Limitación: no se proyectan vértices sueltos |
| 31/12/2026 | `6106277` | QA devolvió E3 (F1, F2), corregidos y aprobada (`5c61c7b`) | Suite completa con Codex y `checkMetalSheet` | Abiertas: F3 (vista de canto se detiene; se repara reasignando), vértices sueltos sin proyectar e interfaz a mano. Sigue 28.16 y 28.17 |
| 31/12/2026 | `ede70da` | 28.16 a 28.19 integradas (documento 15) | Suite completa sin Codex | QA 28.20. Límite: algunas esquinas junto a curvas no admiten barrido |
| 01/01/2027 | `83cfebe` | QA devolvió E4 cuatro veces (rendimiento, límite y borrado de puntos; malla de barridos, STEP reimportado y vaciado; STEP de redondeos, dos veces) y la aprobó en la quinta (`8de9984`) | Suite completa con Codex salvo `checkMetalSheet` (pantalla bloqueada) | **E4 sin cerrar: falta la interfaz a mano.** Límites en `docs/FASE-28-QA.md`: los cuerpos con splines no se vacían y algunos no exportan a STEP. Sigue 28.21 y 28.22 |
| 01/01/2027 | `4c9b99d` | 28.21 a 28.24 integradas (documento 16) | Suite sin Codex y sin `checkMetalSheet` (pantalla bloqueada), firma | QA 28.25 |
| 01/01/2027 | `7784d4b` | Por orden del usuario, 28-E5 y el avance parcial de 28.26 y 28.27 pasan a `main` local **sin validar** | Solo compilación de app y MCP, y firma. No se corrieron pruebas | Pruebas pendientes: QA 28.25, terminar 28.26 y 28.27, 28.28, 28.29 y las manuales |
| 01/01/2027 | `ea9e876` | 28.25 a 28.28 y 27.12 validadas en lo automatizado. Se restauró `checkMetalSheet`, que `dc6cdbb` había quitado, y se corrigió la prueba de la 28.26, que no pasaba | Motor, las 52 comprobaciones con MCP, Codex y Metal, firma y marcos. Detalle en `docs/FASE-28-QA.md` | **Solo faltan las pruebas manuales** de `README-ESTADO.md` para cerrar las fases 27 y 28 |
