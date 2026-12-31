# Otriform · Propuesta de desarrollo para una IA

**Objetivo de producto.** Diseñar una pieza paramétrica, reutilizarla en un ensamble, actualizar todas sus instancias y entregar el conjunto a otra persona que pueda abrirlo y verificarlo en CATIA V5.

**Primera entrega propuesta.** Implementar la tarea 27.08 del [plan de integración](README-INTEGRACION.md). El primer cambio verificable será suprimir y reactivar una perforación sin perder el boceto, la extrusión ni las referencias. Después se completará el reordenamiento.

## Instrucción para iniciar una sesión

Copia este bloque en la IA que tenga acceso al repositorio.

> Lee README-DESARROLLO-IA.md y el tablero de README-INTEGRACION.md. Examina el estado de Git y comprueba qué está implementado. Si la regeneración incremental está integrada y las pruebas de referencia pasan, implementa la primera parte pendiente de 27.08 con interfaz, persistencia y pruebas. Empieza por el caso de la placa perforada descrito abajo. Si 27.08 ya está completa, sigue con la primera tarea pendiente que tenga sus dependencias resueltas. Ejecuta las pruebas, corrige las regresiones y entrega un resumen con evidencias y el siguiente paso concreto. Conserva los cambios ajenos. No publiques ni instales software de terceros sin autorización.

## Cómo retomar el proyecto

El [tablero de integración](README-INTEGRACION.md) conserva los responsables, dependencias y aprobaciones. Esta propuesta ordena el trabajo por valor para el flujo de ensambles y CATIA. Las prioridades de la tabla siguiente son propuestas, no nuevos números de fase. Consulta el [README principal](README.md) para preparar el entorno y usar la aplicación.

Desde la raíz, identifica la versión y revisa tanto los cambios preparados como los que siguen en el directorio de trabajo.

```sh
git status --short --branch
git log -3 --oneline
git diff --stat
git diff --cached --stat
```

Comprueba la base con `scripts/build-app.sh --test` en macOS con Apple Silicon, Xcode, CMake y Open CASCADE. El script recompila la aplicación y reemplaza los artefactos de `build/`. Si falla, registra la prueba, el mensaje y la revisión antes de cambiar código. Distingue una regresión de un fallo de entorno. Si el tablero aún marca 27-E2 en validación, contrasta sus criterios con la revisión local y documenta las comprobaciones pendientes.

## Primera entrega · Historial editable (27.08)

### Caso de prueba

1. Crea un boceto rectangular de 60 × 40 mm, extrúyelo 10 mm y perfora Ø8 mm en el centro. Añade una caja independiente. Guarda los identificadores, las referencias y los volúmenes iniciales.
2. Suprime la perforación. La placa debe quedar maciza y medir 24 000 mm³. La caja sigue intacta. El paso permanece en el historial y se puede reactivar.
3. Reactiva la perforación. El volumen debe volver a 23 497,35 mm³ con tolerancia de 0,03 mm³. Comprueba también la cara de apoyo y los identificadores.
4. Suprime la extrusión. Muestra qué pasos dependen de ella antes de confirmar. Si se cancela, el documento y el historial no cambian. Si se acepta, la perforación queda inactiva y la caja permanece visible.
5. Repite el paso anterior con la perforación ya suprimida manualmente. Reactivar la extrusión debe respetar esa decisión.
6. Mueve la caja antes del boceto. Después intenta mover la perforación antes de la extrusión. El primer cambio debe funcionar y el segundo debe explicar la dependencia y conservar el último orden válido.
7. Verifica deshacer y rehacer cada acción en un solo paso. Guarda con una operación suprimida, vuelve a abrir, reactívala y compara con la geometría inicial. Abre también un documento anterior sin el nuevo campo.

### Dónde implementar

| Parte | Archivos y trabajo |
|---|---|
| Documento | [Model.swift](app/Model.swift) · Revisa `Project`, `Feature`, `Kernel.evaluate` y `regenerate`. Guarda la supresión explícita y calcula la heredada. Evita que una versión anterior regenere silenciosamente pasos suprimidos. |
| Dependencias | [StepGraph.swift](app/StepGraph.swift) · Reutiliza el grafo para recorrer dependientes transitivos y validar el orden candidato con `check`. Comprueba la invalidación de la caché al suprimir o reactivar. |
| Interfaz | [Otriform.swift](app/Otriform.swift) · Añade las acciones en **Historial**. Reutiliza el flujo de edición de `Workspace` y las pilas de deshacer y rehacer. Distingue una supresión voluntaria de una referencia rota. |
| Pruebas | [StepGraphChecks.swift](tests/StepGraphChecks.swift), [WorkspaceChecks.swift](tests/WorkspaceChecks.swift) y [ReuseChecks.swift](tests/ReuseChecks.swift) · Comprueba dependencias, persistencia y equivalencia entre regeneración incremental y completa. Conecta los casos nuevos al ejecutor de pruebas. |

Divide la entrega en dos cambios verificables. Primero resuelve los casos 1 a 5 y 7. Después añade el reordenamiento y repite los siete casos. Deja las ecuaciones y las configuraciones para las tareas siguientes.

## Ruta de desarrollo

| Prioridad | Trabajo y referencia | Prueba de aceptación propuesta |
|---|---|---|
| 1 | **Motor paramétrico** · 27.08 a 27.12. Historial, variables, ecuaciones, configuraciones y acceso desde el asistente y MCP. | Con `largo = ancho / 1,5`, cambiar el ancho de 60 a 90 mm cambia el largo de 40 a 60 mm. Una fórmula circular conserva el último resultado válido. |
| 2 | **Ensambles** · 30.1 a 30.5. Piezas externas, instancias, subensambles, restricciones e interferencias. | Editar una pieza actualiza sus tres instancias sin moverlas. Si falta el archivo, permite localizarlo sin perder el resto del montaje. |
| 3 | **STEP estructurado** · 32.1 y 32.2. Conservar nombres, colores, posiciones, jerarquía e instancias. La jerarquía depende de 30.1. | Exportar y reabrir un conjunto con una pieza repetida y un subensamble. Comparar estructura, transformaciones, colores y volumen. |
| 4 | **CATIA V5** · 32.5 cubre la evaluación de traductores. La implementación de CATProduct es una ampliación propuesta. | Completar el recorrido de aceptación de la sección siguiente con archivos nativos. |
| 5 | **Recuperación y rendimiento** · Trabajo transversal propuesto. Autoguardado, recuperación y medición de memoria. | Interrumpir una edición en una copia de prueba y recuperarla sin sobrescribir el original. Medir apertura y edición de 50 y 100 componentes. |
| 6 | **Bocetos y sólidos** · Fases 28 y 29. Restricciones simultáneas, proyección, splines, nervaduras y patrones. | Modificar una cota y regenerar el patrón. Una restricción incompatible debe indicar el conflicto y conservar la pieza. |
| 7 | **Planos** · Fase 31. Hojas persistentes, cotas asociativas, tolerancias y lista de materiales. | Cambiar el ancho de 60 a 80 mm actualiza la cota. Tres instancias generan una fila con cantidad 3. |
| 8 | **Superficies** · Fase 33. Recortar, unir y cerrar superficies. | Formar un sólido válido con volumen positivo y señalar los bordes abiertos cuando no cierre. |
| 9 | **Simulación** · Fase 34. Elegir mallador y solucionador tras revisar compatibilidad y licencias. | Comparar una viga con una solución analítica y documentar error y convergencia al refinar la malla. |
| 10 | **Fabricación** · Fase 35. Chapa, soldadura, moldes y mecanizado. | Comparar un desarrollo con medidas conocidas y simular trayectorias, límites y colisiones antes de cualquier prueba física. |

## CATIA V5 · Qué reutilizar y qué falta

La revisión `fd756c6` incorporó un adaptador experimental. **Archivo → Abrir** ya separa los sólidos de un STEP. **Importar STEP** agrega un único sólido al documento actual. El código de [io.cpp](engine/src/io.cpp) recorre sólidos y [Model.swift](app/Model.swift) los guarda como operaciones importadas. Se pierde la relación entre una pieza y sus instancias.

- **Abrir CATPart y CATProduct** depende de un conversor externo. El [adaptador de macOS](scripts/catia-convert) y el [script de Windows](scripts/catia-v5.ps1) requieren configuración aparte. Consulta la [guía de instalación](README.md#intercambio-con-catia-v5).
- **Exportar CATPart** convierte el cuerpo seleccionado y comprueba que se pueda recuperar un sólido. Falta comparar medidas y volumen con el original.
- **Exportar CATProduct** sigue pendiente. Diseña primero la relación entre pieza, instancia y montaje. Para el adaptador actual, define cómo entregar juntos el archivo principal y sus piezas vinculadas, cómo resolver nombres repetidos y cómo evitar reemplazos parciales si falla la conversión.
- **Escala**. El documento admite hasta 512 operaciones y 32 MiB. Mide el coste de repetir geometría antes de aumentar esos límites.

### Prueba de entrega de un ensamble

Usa una placa, dos instancias del mismo tornillo y un subensamble. Registra nombres, cantidades, posiciones y volúmenes. Exporta a una carpeta nueva, mueve la carpeta completa y abre el CATProduct en CATIA V5. Comprueba que las referencias sigan resolviéndose. Vuelve a abrirlo en Otriform y compara los datos iniciales. Repite con una pieza ausente y verifica que se identifique cuál falta.

Ejecuta `python3 tests/catia_adapter.py` para verificar el intercambio simulado. Si no hay CATIA o archivos de referencia, registra la validación nativa como pendiente. Un STEP con extensión cambiada no sirve como prueba de compatibilidad.

## Cierre de cada entrega

```sh
git diff --check
git diff --cached --check
scripts/build-app.sh --test
```

Informa de la tarea terminada, los archivos modificados, los comandos y sus resultados, las pruebas manuales pendientes y el próximo caso que debe resolverse. Si actúas como orquestador, actualiza el tablero de integración con la evidencia. Si trabajas en una sola tarea, entrega esa información al responsable del tablero.
