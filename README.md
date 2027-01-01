<img src="app/Otriform.png" alt="Otriform by Otrilsoft" width="420">

# Otriform

CAD paramétrico local para macOS, de la familia Otrilsoft. Antes se llamaba Foxium: los documentos `.foxium` se siguen abriendo, y si existe la carpeta de datos anterior, las cuentas del asistente siguen en ella para no perder la sesión.

CAD mecánico local para macOS en Apple Silicon. SwiftUI y MetalKit presentan el modelo. Open CASCADE construye y valida los sólidos en C++20 mediante una API C. Las operaciones y los documentos manuales funcionan sin conexión.

[Qué funciona, qué falta y qué sigue](README-ESTADO.md) · Resumen del proyecto.

[Propuesta de desarrollo para una IA](README-DESARROLLO-IA.md) · Instrucción de inicio, primera entrega y ruta hasta CATIA V5.

[Plan maestro de integración](README-INTEGRACION.md) · Fases 27 a 35, tablero de progreso, encargos y pruebas.

[Guía anterior de desarrollo con varios agentes](README-AGENTES.md) · Historial de las fases 21 a 26.

## Estado del desarrollo

**Otriform ya guarda y recupera la placa de prueba, y el cliente MCP de Codex puede solicitar y descartar una propuesta.** Las pruebas automáticas recorren el flujo manual en el modelo de la app. Bambu Studio laminó el STL exportado. Quedan por verificar los controles de la interfaz, la impresión física y el recorrido completo desde una petición en español hasta la aprobación local.

La numeración sigue el plan de implementación de Otriform, que adelantó la placa imprimible a la fase 2.

| Fase | Ya está implementado | Qué falta para cerrar |
| --- | --- | --- |
| **0. Motor y entorno** | C++20 y OCCT en ARM64, adaptador C, pruebas del motor, intercambio STEP/STL y prueba MCP por stdio. | Criterio técnico de esta fase verificado en el Mac de desarrollo. |
| **1. App nativa y visor 3D** | SwiftUI, visor Metal, caja y cilindro, órbita, zoom, desplazamiento, vistas ortogonales, ajuste, cuadrícula y ejes. | Probar interacción real con mouse y trackpad, Retina y rendimiento del visor. Se verificó la inicialización del pipeline Metal. |
| **2. Perforaciones y primera pieza** | Resta de sólidos, perforaciones, selección de cuerpos y caras, medición y STL. Se verificó el cierre del STL de 60 × 40 × 10 mm y se laminó en Bambu Studio. | Repetir el flujo desde la interfaz e imprimir la placa de prueba en la Bambu Lab A1. |
| **3. Documentos e historial** | Formato `.otriform` versionado, regeneración de operaciones, guardado atómico y deshacer/rehacer. El B-Rep de los sólidos importados queda incorporado al documento. | Validar los diálogos de guardado y apertura. Las pruebas ya cubren archivos dañados, versiones incompatibles y errores de escritura. La regeneración actual evalúa el historial completo. |
| **4. Bocetos y extrusión** | Rectángulos y círculos en XY, XZ y YZ, edición numérica, colocación con clic, ajuste a rejilla y previsualización de extrusión. | Verificar visualmente la colocación, la edición y la previsualización en los tres planos. Las pruebas comprueban posición, dimensiones, volumen y descarte de la vista previa para ambos perfiles en cada plano. |
| **5. Intercambio y MVP manual** | Importación STEP de un sólido, exportación STEP/STL y ZIP ARM64 con bibliotecas incluidas y firma local. | Probar el paquete en otro Mac ARM64 sin Homebrew y revisar el visor y los bocetos con VoiceOver. Revisar licencias y notarización antes de una distribución general. |
| **6. Transacciones para MCP** | Planes tipados, borradores aislados, aprobación local, aplicación como un lote, deshacer por lote, revisión e idempotencia. | Verificar el selector nativo. Las pruebas ya cubren cancelación, rechazo de solicitudes simultáneas, errores de escritura y reintentos. |
| **7. Servidor MCP local** | Helper con el SDK Swift fijado, stdio y socket Unix privado. Tras desconectar el cliente simulado, Codex consultó la misma sesión, pidió una vista previa y la descartó. | Probar una desconexión durante una operación y la recuperación del cliente. |
| **8. Codex y autorización** | Autorización por documento, sesión revocable, expiración, límites y aprobación en Otriform. | Verificar la aprobación desde la interfaz. Se probaron caducidad de propuesta y sesión con reloj simulado, revocación, rechazo de otro documento y renovación. |
| **9. Diseño en español** | Herramientas para proponer operaciones, editar parámetros y solicitar exportación. El plan tipado de la placa de cuatro agujeros tiene cobertura automática. | Pedir la pieza desde Codex en español y comprobar que pide aclaraciones cuando faltan medidas. Repetir el flujo de edición y exportación con aprobación local. |
| **10. Validación y MVP asistido** | Medición y validez B-Rep, cierre de la malla visual y comparación de la envolvente con el volumen de impresión configurado. | Evaluar prompts en español, repetir regresiones tras fallos de sesión y verificar el paquete completo. El análisis actual cubre cierre y dimensiones en la orientación elegida. |
| **11. Visor y navegación** | Manipulador XYZ, cubo de orientación, seis vistas ortogonales, aristas, resaltado de caras, cotas, acabados y paneles ocultables. | Revisar la interacción y el rendimiento con modelos grandes en pantalla Retina. |
| **12. Modelado con varios cuerpos** | Selección múltiple, desplazamiento, giro, copias, unión, resta e intersección con vista previa e historial. | Validar los controles en macOS y probar piezas importadas complejas. |
| **13. Redondeos, chaflanes y vaciado** | Selección de aristas, contorno de cara o cuerpo completo, chaflán simétrico y vaciado hacia dentro con una abertura. Vista previa, historial y MCP. | Revisar la selección en geometrías complejas y comprobar las tolerancias en piezas impresas. |
| **14 y 14.1. Bocetos** | Perfiles sobre planos principales y caras planas, elipses, arcos, polígonos regulares, ranuras, hasta 32 huecos circulares, cotas de cuerda y dirección, reglas horizontal, vertical y rígida. | Ver 14.2. |
| **14.2. Bocetos paramétricos** | Relaciones entre cuerdas, tangencia consecutiva, recorte de esquinas, extensión de rectas, trayectorias abiertas, 15 restricciones geométricas y dimensionales resueltas a la vez, diagnóstico de grados de libertad, geometría de construcción, varios contornos con elección de regiones, proyecciones asociativas, splines y trayectorias 3D ([guía](docs/Sketcher.md)). | Validar las trayectorias 3D y probar el editor a mano, con teclado y con VoiceOver. |
| **15. Patrones y simetría** | Patrones rectangulares y circulares de perforaciones, copia reflejada en planos principales desplazables. | Repetir cuerpos y otras operaciones. |
| **16. Modelado avanzado** | Revolución, extrusión en ambos sentidos y corte o relieve en caras planas. | Ver 16.1. |
| **16.1. Formas avanzadas** | Barrido circular por una trayectoria plana, transición entre dos perfiles, extrusión directa de caras y roscas helicoidales en componentes. | Barrido de sección libre, más secciones de transición, roscas sobre caras existentes y desmoldeo. |
| **17. Mecánica** | Diámetros editables de paso libre M3, M4, M5, M6, M8 y M10. Avellanado de 90° desde el extremo positivo. | Ver 17.1. |
| **17.1. Componentes** | Engranajes rectos, rodamientos de bolas, tornillos hexagonales, varillas, tuercas y arandelas. | Validación física de ajustes y jaulas de rodamientos. |
| **18. Montaje** | Alineación por eje, articulaciones de giro y deslizamiento con límites y medición de interferencias. | Ver 18.1. |
| **18.1. Simulación** | Trenes planos de engranajes externos, rodamientos, giros y deslizamientos en Metal. | Dinámica de contacto, fuerzas, ejes inclinados y acoplamiento de ruedas solidarias en un mismo eje. |
| **19 y 19.1. Planos técnicos** | Tres proyecciones, líneas ocultas, cotas exteriores con tolerancia simétrica, diámetro seleccionable en planta, sección XZ desplazable, PDF A0 a A4 y DXF de una vista. | Cotas asociativas, tolerancias individuales y geométricas, ejes, detalles ampliados y cortes en otros planos. Validar el intercambio en CAD/CAM externo. |
| **20. Asistente** | Chat con ChatGPT, Claude o Apple Intelligence. Propone hasta 60 operaciones juntas de un catálogo de 62, con vista previa, aprobación y deshacer. Corrige solo las propuestas que el motor rechaza. Apple Intelligence se limita a una caja, cilindro o perforación pasante XY por mensaje. | Verificar con cuentas reales la elección de modelo y los adjuntos. Articulaciones. |
| **21. Restricciones** | Puntos fijos, longitudes fijas combinables con reglas de dirección e igualdad de cuerdas con referencia editable. Grados de libertad locales en perfiles rectos y detección de reglas dependientes o incompatibles, con los segmentos implicados. | Solución simultánea general, ecuaciones y splines. Incluir arcos y reglas relativas en el recuento. Probar el panel a mano. |
| **22. Componentes** | Inventario de cuerpos visibles con material y masa, exportación CSV por instancia y vista explosionada que no altera el documento. | Agrupar por referencia de pieza, subensamblajes y colisiones dinámicas. Probar a mano la vista explosionada. |
| **23. Chapa** | Uno o dos pliegues de 1° a 179°, cada uno con sentido, radio y factor K. Rechazo de tramos que se tocan o se cruzan. Desarrollo y perímetro de corte DXF. | Más de dos pliegues, alivios, marcas de pliegue en el DXF y desarrollo tras operaciones posteriores. Abrir el DXF en un lector externo. |
| **24. Superficies** | Vista previa de una superficie B-spline con pesos iguales sobre una red de 2 a 16 puntos por lado, con alturas editables. | Pesos y separación editables, y guardar la superficie o convertirla en sólido. |
| **25. Análisis** | Material por pieza con densidad y módulo de Young, masa, centro de masa y tracción axial. Barras 1D por elementos finitos con apoyos, cargas nodales, reacciones y referencia analítica. | Mallado y análisis 3D, sección variable y apoyos intermedios. |
| **26. CAM** | Simulación local del fresado exterior del desarrollo de una chapa: aproximación, bajada, corte y retirada. | Contornos cóncavos, varias pasadas, posprocesador de máquina y validación física. |
| **27. Motor paramétrico** | El historial conserva las referencias de caras y aristas. Permite reordenar y suprimir pasos, usar fórmulas y guardar configuraciones. Solo recalcula los pasos afectados. | Validar la fase completa, incluidas las pruebas manuales. |

### Orden del trabajo pendiente

1. **Cerrar el flujo manual.** Desde el ZIP, crear un rectángulo de 60 × 40 mm, extruirlo 10 mm y perforar Ø8 mm. Editar el ancho, deshacer, rehacer, guardar y reabrir. Exportar ambos formatos, reimportar el STEP y comprobar las medidas.
2. **Validar impresión y distribución local.** Confirmar el perfil de la A1, imprimir una pieza de prueba no crítica y comprobar el ZIP en otro Mac ARM64 sin herramientas de desarrollo.
3. **Cerrar el flujo de Codex.** Pedir la placa de 80 × 50 × 10 mm con cuatro perforaciones Ø6 mm, verificar la vista previa y aprobar en Otriform. Repetir con un cambio de espesor, una exportación y una solicitud ambigua. Ejecutar también los casos de cancelación, revisión obsoleta y sesión revocada.

## Plano técnico de un cuerpo

Selecciona un solo cuerpo del historial y abre **Exportar → Plano técnico 2D · PDF y DXF…**. La hoja muestra planta, alzado y perfil derecho en tercer diedro. Para la sección A–A, escribe la coordenada Y absoluta en mm y pulsa **Actualizar**. La línea en planta marca el corte XZ y el rayado representa el material intersectado. Desactiva la sección si el plano pasa por un espacio vacío.

**Cotas exteriores ±** aplica la misma tolerancia simétrica en mm a las tres dimensiones exteriores del PDF. Déjalo vacío para omitirla. En **Diámetro en planta**, selecciona un círculo visible por diámetro y coordenadas X/Y para añadir su centro y una cota Ø con directriz. La tolerancia exterior no se aplica al diámetro. Revisa la legibilidad en piezas con aristas muy próximas.

**Guardar PDF** conserva la hoja horizontal del formato elegido en **Hoja** (A4 a A0) de la vista previa con escala automática y cotas exteriores. Imprime al 100 %. **Guardar DXF** exporta la vista elegida en coordenadas del modelo, en mm a escala 1:1. Incluye solo aristas visibles o el contorno de la sección. Los círculos completos visibles que el motor reconoce en las tres proyecciones se exportan como CIRCLE. Las demás curvas y las secciones se aproximan mediante segmentos LINE con deflexión objetivo de 0,01 mm. Una proyección puede incluir aristas interiores. Revisa los contornos y tolerancias antes de mecanizar.

El plano corresponde al cuerpo al abrir el diálogo. Vuelve a generarlo después de editar la pieza. El documento .otriform no guarda la hoja ni la posición del corte, la tolerancia o el diámetro elegido.

## Bocetos, chapa y análisis

- En un perfil libre o trayectoria, **Fijar punto** bloquea las coordenadas del vértice marcado en rojo. **Fijar longitud** conserva la distancia al siguiente punto y se combina con reglas como horizontal o perpendicular. Edita **Cuerda (mm)** para cambiar esa distancia. Libera la longitud antes de igualarla a otra. Los ajustes se guardan con el boceto. El cálculo iterativo puede no converger en ciclos complejos. En tal caso se descarta el cambio.
- El panel **Restricciones** del mismo editor muestra los grados de libertad y los segmentos con reglas dependientes o incompatibles. El diagnóstico es local y puede variar con tramos alineados. Rígido, paralelo, perpendicular, tangente e igual cuerda quedan fuera del recuento, y de los arcos solo cuenta la cuerda. Si hay alguno, se indica «Cálculo parcial» y el número es un máximo.
- En un perfil libre, selecciona un segmento, elige **Regla → Igual cuerda** y ajusta **Referencia**. Edita la longitud del segmento de referencia. En un arco se iguala la distancia entre extremos.
- En **Crear → Chapa plegada**, introduce los dos tramos rectos medidos hasta las tangencias, ancho, espesor, radio interior, giro desde la chapa plana (1° a 179°) y factor K. Los documentos sin ángulo usan 90°. El desarrollo suma los tramos y el giro en radianes × (radio + K × espesor), según la [fórmula de factor K](https://help.solidworks.com/2015/English/SolidWorks/sldworks/c_K_Factor.htm). Calibra K con la herramienta y el material reales. Aplica y selecciona el cuerpo de chapa para **Exportar → Desarrollo de chapa · DXF de corte**. Solo se incluye el perímetro, sin marcar los pliegues.
- Activa **Segundo pliegue** para añadir el tramo C con su propio giro, sentido, radio interior y factor K. Dos giros en el mismo sentido forman una U y en sentidos opuestos una Z. El inspector muestra los centros de pliegue medidos desde A. Con tramos de 40, 20 y 30 mm, dos giros de 90°, radio de 3 mm, espesor de 2 mm y K de 0,4, el desarrollo mide 101,9381 mm.
- Con la chapa seleccionada, **Exportar → Simular fresado exterior del desarrollo…** dibuja el recorrido del centro de la fresa. Ajusta diámetro, profundidad, avance y altura de retirada. Los valores iniciales son ejemplos, no recomendaciones de corte. No genera código de máquina ni sustituye la validación física.
- **Material físico**, en el inspector del cuerpo seleccionado, asigna nombre, densidad en g/cm³ y módulo de Young opcional en GPa. Es independiente de **Acabado**. Las copias y las operaciones posteriores heredan el material mientras no tengan uno propio. La unión de dos piezas con materiales distintos queda sin material.
- **Vista → Lista de componentes y masa** muestra una fila por cuerpo visible, la masa total y el centro de masa, y exporta el inventario CSV. El nombre corresponde a la última operación. Las piezas sin material usan la densidad uniforme del diálogo y se marcan con ≈ como estimación. El valor inicial de 7,85 g/cm³ es un ejemplo y no se guarda.
- **Vista → Análisis del cuerpo seleccionado** calcula la masa, el centro de volumen y el centro de masa. En cajas y cilindros sin modificar también estima [tracción axial](https://eng.libretexts.org/Bookshelves/Mechanical_Engineering/Strength_of_Materials/05%3A_Axial_Loading) uniforme en Z con tensión F/A y alargamiento FL/(EA). Usa N, mm y módulo en GPa. Solo aplica a pequeñas deformaciones elásticas. No verifica resistencia, uniones ni seguridad de la pieza.
- **Vista → Análisis de barra 1D…** divide una barra recta en elementos axiales y compara desplazamientos, tensiones y reacciones con la solución analítica. Requiere un material con módulo de Young y al menos un extremo fijo. Cada carga debe caer en un nodo. La longitud y el área se rellenan en cajas y cilindros sin modificar. En las demás piezas las introduces tú. No es un cálculo 3D de la pieza.
- **Componentes e historial.** La barra lateral alterna entre **Componentes**, con carpetas, copias agrupadas y un ojo para ocultar cada fila, e **Historial**. Con clic derecho en una pieza puedes aislarla, renombrarla o moverla a otro componente.
- **Vista → Ocultar, Aislar o Mostrar todo** (⇧⌘H, ⇧⌘I, ⌥⇧⌘H) y **Vista → Vista en corte** muestran el interior sin cambiar el documento ni las exportaciones.
- **Piezas repetidas.** Al añadir un paso a una pieza con copias, elige **Cambiar las N** o **Solo esta**. Si el paso no se puede trasladar a las demás, el inspector explica por qué.
- **Vista → Vista explosionada…** separa los cuerpos visibles entre 0 y 300 %. **Restablecer** los devuelve a su posición. Solo cambia la presentación.
- **Boceto → Superficie NURBS (vista previa)…** dibuja una superficie abierta a partir de las alturas de una red de puntos. No tiene volumen ni masa, no se exporta y no se añade al documento.

## Abrir o compilar

Descomprime `build/Otriform-arm64.zip` en una carpeta local sin sincronización y abre `Otriform.app`. El paquete de desarrollo lleva sus bibliotecas dinámicas y una firma local ad hoc. El mínimo de esta compilación es macOS 27.0, que coincide con el binario de OCCT usado.

Para compilar se requiere Xcode, Homebrew y Python 3. La configuración verificada usa Xcode 27.0, Swift 6.4, CMake 4.5.2 y OCCT 8.0.2.

```sh
brew install cmake opencascade
swift build --package-path mcp --scratch-path build/mcp
scripts/build-app.sh --test
```

El paso de Swift Package Manager habilita MCP. Puedes omitirlo en una compilación limpia del CAD manual. La aplicación queda en `build/Otriform.app` y el ZIP en `build/Otriform-arm64.zip`.

### IntelliSense en VS Code

Abre la carpeta raíz de Otriform. CMake genera `build/engine/compile_commands.json` con los argumentos de C++20 y las rutas de Open CASCADE. La extensión C/C++ lee esa base mediante `.vscode/settings.json`. Si el panel Problemas conserva diagnósticos C/C++(1696) antiguos tras compilar, usa **C/C++: Reset IntelliSense Database** desde la paleta de comandos.

## Crear la primera pieza

1. En **Crear**, elige **Caja** y aplica las medidas 60 × 40 × 10 mm.
2. Con el cuerpo seleccionado, elige **Perforar**. Aplica Ø8 mm en XY con centro U30, V20.
3. Comprueba el volumen de 23 497.35 mm³. Usa arrastre para orbitar, Mayúsculas + arrastre para desplazar y la rueda o el gesto de pellizco para ampliar.
4. Puedes editar una operación desde **Historial**. Un cambio inválido conserva el modelo anterior.
5. Guarda como `.otriform` o exporta el cuerpo seleccionado a STEP o STL. Usa milímetros al importar el STL en el laminador.

Para repetirlo con boceto, crea un **Rectángulo** o **Círculo**. Define el plano y las dimensiones. Puedes colocar la esquina del rectángulo o el centro del círculo con un clic en la cuadrícula. Desactiva **Ajustar a la cuadrícula** para colocar el punto libremente o escribe sus coordenadas exactas en el inspector. Aplica el boceto y elige **Extruir → Previsualizar** para comprobar el resultado antes de aplicarlo. Usa **Vista → Cuadrícula y ejes** para controlar la referencia 3D.

Abrir y guardar utiliza un documento JSON versionado, con B-Rep incorporado para sólidos importados. El historial se regenera desde el documento al abrirlo.

## Editar el historial

En **Historial**, haz clic derecho sobre un paso. Si forma parte de un grupo, despliega primero el grupo.

- **Suprimir** conserva el paso y deja de calcularlo. Si hay pasos que dependen de él, revisa la lista antes de confirmar. Las demás piezas siguen activas.
- **Reactivar** recupera el paso y los que dependían de él. Los que suprimiste por separado se mantienen inactivos. Si un paso depende de otro suprimido, usa **Ir a** para localizar el origen.
- **Subir un paso** y **Bajar un paso** cambian el orden de cálculo. Si intentas colocar una operación antes de su boceto o su pieza base, se conserva el orden anterior y se indica la dependencia.

Usa ⌘Z para deshacer una acción y ⇧⌘Z para rehacerla. El documento se guarda en versión 21 para conservar las configuraciones, las fórmulas, las restricciones, las splines, las trayectorias 3D, los [detalles de dos medidas, el desmoldeo, las nervaduras y los patrones de operaciones](docs/Modelado-solidos.md). Otriform abre documentos anteriores. Si necesitas seguir usando una versión anterior de la aplicación, conserva una copia del original.

## Variables y ecuaciones

1. Abre **Crear → Variables del documento** antes de empezar una operación. Escribe una definición por línea y pulsa **Aplicar**.

   ```text
   ancho = 60 mm
   largo = ancho / 1,5
   espesor = 10 mm
   giro = 45°
   ```

2. En **Crear → Caja**, escribe `ancho`, `largo` y `espesor` en Ancho X, Largo Y y Altura Z. El inspector muestra el resultado de cada fórmula. Pulsa **Aplicar**.
3. Vuelve al editor de variables y cambia la primera línea a `ancho = 90 mm`. La caja pasa de 60 × 40 × 10 a 90 × 60 × 10 mm. Deshaz el cambio con ⌘Z.
4. Puedes escribir una expresión directamente en una medida, por ejemplo `ancho / 2 + 3 mm`. Sustituye la expresión por un número y aplica para dejar esa medida fija.

Usa nombres que empiecen con una letra. Se admiten coma y punto decimal, paréntesis, `+ - * /`, `− × ÷`, `pi`, `abs`, `sqrt`, `sin`, `cos` y `tan`. Las funciones trigonométricas usan grados. Los números sin unidad toman la unidad de destino al asignarlos a un campo. Para sumar o restar, ambos términos deben tener la misma unidad. Puedes multiplicar por un número sin unidad y dividir dos medidas iguales en unidad para obtener una proporción.

El editor acepta hasta 128 variables por documento, 512 bytes por expresión y 24 niveles de paréntesis. Si una variable sigue en uso, cambia primero las medidas que la mencionan antes de eliminarla. Si la edición falla, se conserva la última geometría válida.

Las fórmulas se introducen en medidas continuas del inspector, incluidos bocetos simples, extrusiones, perforaciones, patrones, giros y componentes mecánicos. Los recuentos enteros, los perfiles libres y el editor de chapa conservan sus controles numéricos. Para aplicar una fórmula a todas las copias enlazadas, edita la pieza original.

## Configuraciones de pieza

Abre [Placa-configurable.otriform](examples/Placa-configurable.otriform) y entra en **Crear → Configuraciones de pieza**. Pulsa **Activar** junto a **90 mm maciza** y cierra el panel. La placa cambia de ancho y desaparece el agujero. Vuelve a **60 mm perforada** para recuperarlo.

Para crear variantes propias, vincula primero las cotas a variables como en el ejemplo anterior.

1. Abre **Crear → Configuraciones de pieza**, escribe el nombre de la primera variante y pulsa **Nombrar actual**.
2. Escribe otro nombre y pulsa **Duplicar y activar**. Cierra el panel.
3. Cambia las medidas en **Crear → Variables del documento** o suprime pasos en **Historial**. Estos cambios solo afectan a la configuración activa.
4. Guarda el documento. Al abrirlo de nuevo, la última configuración activa se recupera con sus medidas. El título de la ventana, el menú **Exportar** y el nombre de archivo sugerido indican la variante activa.

Las variantes comparten las operaciones, su orden, las fórmulas, los nombres y los materiales. Una cota fija se modifica en todas ellas. Para añadir una fórmula compartida, define sus variables en cada configuración. Para omitir un paso en una sola variante, usa **Suprimir**. Eliminar un paso lo quita de todas.

El documento admite hasta 128 configuraciones. Puedes renombrar la activa y eliminar variantes. Para eliminar la activa debes elegir su reemplazo. La última se conserva. Al cerrar el panel, ⌘Z deshace el último cambio.

## Intercambio con CATIA V5

**Sin conversor** usa **Archivo → Abrir** con un STEP (`.step` o `.stp`) guardado desde CATIA. En sentido inverso, selecciona el cuerpo en Otriform, usa **Exportar → STEP**, abre ese archivo en CATIA y guárdalo como `.CATPart`.

**Con conversor** usa **Archivo → Abrir** para `.CATPart` o `.CATProduct`. Para crear una pieza selecciona un sólido y usa **Exportar → CATIA V5 · CATPart**. La exportación vuelve a convertir la pieza a STEP y exige un sólido legible antes de escribir el destino. No genera ensambles `.CATProduct`.

**Abrir** crea un documento nuevo con cada sólido en su posición. Guarda como `.otriform` para conservar los cambios. Solo se transfieren sólidos, sin superficies sueltas, jerarquía, restricciones ni historial paramétrico. Comprueba las medidas y la cantidad de cuerpos, especialmente si faltan referencias externas. El límite es de 512 sólidos y 32 MiB por archivo, incluido el documento generado. **Importar STEP** sigue agregando un solo sólido al documento actual.

### Configurar el adaptador opcional para Windows

El adaptador experimental usa una sesión dedicada de CATIA V5 con intercambio STEP habilitado. Requiere una carpeta privada compartida con Windows. Solo deben poder escribir en ella los usuarios de confianza de ambos equipos, porque CATIA abrirá automáticamente las solicitudes mientras el script esté activo.

1. En el Mac, ejecuta desde la raíz del repositorio en Terminal.

   ```bash
   mkdir -p "$HOME/Otriform-CATIA" "$HOME/Library/Application Support/Otriform"
   install -m 755 scripts/catia-convert "$HOME/Library/Application Support/Otriform/catia-convert"
   ```

2. Comparte únicamente `~/Otriform-CATIA` con Windows con permisos de lectura y escritura. En este ejemplo Windows la monta como `Z:\`. Para ensambles, coloca el `.CATProduct` directamente en esa carpeta y conserva las rutas relativas de sus piezas. En CATIA configura STEP para exportar el ensamble a un solo archivo.
3. Copia [catia-v5.ps1](scripts/catia-v5.ps1) a Windows. Abre CATIA V5 sin documentos y, desde la carpeta del script, ejecuta en Windows PowerShell 5.1 con el mismo usuario.

   ```powershell
   .\catia-v5.ps1 -Folder 'Z:\'
   ```

4. Deja la consola abierta mientras trabajas. Si falla una conversión, revisa la consola y los diálogos de CATIA. Cada conversión tiene un límite de unos tres minutos. Detén el script con Ctrl+C cuando termines. Para validar la instalación, exporta la placa de ejemplo a CATPart, vuelve a abrirla y comprueba las dimensiones y el agujero. Prueba también un CATProduct con todas sus piezas.

Si ya dispones de otro traductor, puedes instalar tu propio ejecutable de confianza en la misma ruta `catia-convert`. Otriform le pasa dos argumentos, la ruta de entrada y la de salida. Debe convertir CATPart o CATProduct a STEP y STEP a CATPart, y salir con código cero solo al terminar correctamente. La prueba `python3 tests/catia_adapter.py` simula el extremo Windows.

## Dibujar y extruir un perfil libre

1. Abre **Boceto → Perfil libre** y elige XY, XZ o YZ. Haz clic para añadir entre 3 y 128 vértices. El último se conecta al primero automáticamente. Deja el primer punto sin repetir.
2. Arrastra un vértice o selecciónalo en **Punto** y ajusta sus coordenadas U y V en milímetros. **Rejilla** controla el ajuste al dibujar. **Cotas** muestra la longitud de los lados que tienen espacio para una etiqueta.
3. Cada punto controla el segmento que sale de él. Cambia **Cuerda** para ajustar la distancia entre extremos y **Regla** para dejarlo libre, horizontal, vertical o rígido. Al arrastrar, un segmento rígido conserva su longitud y dirección. **Deshacer** en el editor revierte el último cambio local.
4. Pulsa **Aplicar boceto** y luego **Extruir → Previsualizar**. Para modificar la pieza vuelve a **Historial → Perfil libre → Editar boceto**. Al aplicar, Otriform regenera las operaciones siguientes. Los segmentos cruzados, puntos coincidentes y perfiles sin área se rechazan.

Para probar, dibuja una L con los pares U y V `(0,0), (60,0), (60,10), (20,10), (20,40), (0,40)`. Con 5 mm de extrusión el volumen es de 6 000 mm³. Por MCP, `create_polygon` recibe `plane` y `pointsMm` como lista de pares y se puede enlazar con `extrude` mediante `resultRef`.

### Bocetos en caras y herramientas mecánicas

* En una caja de 60 × 40 × 10 mm selecciona la cara superior y abre **Boceto → Sobre cara seleccionada → Plantilla → Ranura**. La zona gris representa la cara. U y V parten del centro de área de la cara, que puede quedar fuera de una superficie cóncava. Pulsa **Aplicar boceto → Extruir → Cortar**, introduce 3 mm y previsualiza. **Añadir** genera un relieve hacia fuera. Al editar la base comprueba la vista previa, ya que una operación que cambie la numeración de caras puede alterar el soporte.
* **Plantilla** está disponible al empezar un perfil vacío. **Dirección** orienta la cuerda respecto a U y la deja rígida. **Arco** admite de −180° a 180°. El valor cero traza una recta. **Añadir hueco** permite hasta 32 aberturas circulares separadas, completamente interiores.
* Para una revolución, dibuja un perfil libre a la derecha del eje V en un plano principal. Selecciónalo y usa **Boceto → Revolución alrededor de V**. Para extruirlo, **Extruir → Ambos sentidos** permite dos distancias independientes.
* **Transformar → Simetría** conserva el cuerpo original. **Transformar → Patrón de agujeros y avellanado** distribuye hasta 64 centros alrededor de U y V. El patrón circular recorre una vuelta completa. Para un solo avellanado usa una columna y una fila. Revisa holguras y profundidad según la tornillería elegida. El avellanado toma la cota máxima del cuerpo, por lo que requiere una cara plana en ese extremo.
* **Asistente** abre el chat en el panel derecho. Consulta [Diseñar con el asistente](#diseñar-con-el-asistente). La prueba opcional del modelo se activa con `OTRIFORM_TEST_AI=1 scripts/build-app.sh --test`.

**Compatibilidad.** Otriform abre documentos de las versiones 1 a 8. Al guardar escribe la versión 8, que conserva referencias de caras y aristas. Las versiones anteriores no pueden abrir esos archivos. Si necesitas usar una versión antigua, conserva una copia del original.

### Operaciones avanzadas

* En **Perfil libre → Regla**, elige **Paralelo** o **Perpendicular** y selecciona la cuerda de referencia. **Tangente** usa la salida del segmento anterior. Una relación ajusta el punto final y mantiene la longitud actual de la cuerda. Si surgen conflictos, libera una regla. **Recortar** sustituye una esquina por un tramo recto y **Extender** prolonga los vecinos del tramo elegido hasta su intersección.
* En **Boceto → Trayectoria abierta**, marca dos o más puntos. Aplica y elige **Boceto → Barrido circular · Sweep**. Los arcos se definen por su ángulo. En un perfil cerrado se omite el último tramo de cierre.
* Crea dos bocetos en el mismo plano, por ejemplo círculos de radios 10 y 5. Selecciona el primero en el historial y usa **Boceto → Transición · Loft** para elegir el segundo. Define la distancia normal al plano. Admite rectángulos, círculos y perfiles libres sin huecos.
* Haz clic derecho en una cara para abrir sus operaciones. Sobre una cara plana, arrastra verticalmente con **⇧⌥**. Al soltar se previsualiza la extrusión. Arriba añade material y abajo corta. Revisa la distancia en el inspector antes de aplicar. El arrastre derecho desplaza la vista.
* En **Crear → Componentes mecánicos**, selecciona la pieza y la métrica. La rosca derecha se modela mediante un corte helicoidal de 60° con crestas y fondos planos. Admite entre 1 y 80 vueltas. La tuerca usa 0,1 mm de holgura radial. Son modelos de referencia, sin certificación dimensional o de carga. Prueba el ajuste antes de usarlos. Para comprobar las seis métricas al compilar usa `OTRIFORM_TEST_METRICS=1 scripts/build-app.sh --test`.
* Selecciona la base y después otro cuerpo con **⌘ + clic**. En **Combinar → Ensamblar por eje**, el segundo se centra en el extremo positivo de la caja envolvente del primero. Ajusta la separación, previsualiza y aplica. Para medir el volumen compartido vuelve a seleccionar ambos cuerpos y elige **Combinar → Comprobar interferencia**.

### Manipulador XYZ, engranajes y articulaciones

1. **Mover una pieza.** Selecciona un cuerpo y arrastra la flecha roja X, verde Y o azul Z. Mantén ⇧ para ajustar a milímetros enteros o usa Esc durante el arrastre para descartarlo. Al soltar, revisa la vista previa y pulsa **Aplicar** o **Cancelar**. Los ejes que apuntan a la cámara se ocultan. Gira la vista para acceder a ellos. Puedes ocultar las flechas en **Vista → Manipulador XYZ**.
2. **Crear un engranaje.** Abre **Crear → Componentes mecánicos → Engranaje recto**. Admite de 18 a 120 dientes, módulo de 0,2 a 10 mm, espesor y diámetro de agujero (0 para un centro macizo). Los flancos aproximan la evolvente por interpolación con un ángulo de presión de 20°. El pie usa una unión radial al círculo de fondo cuando queda por debajo del círculo base. No se modelan redondeos de fabricación ni juego entre dientes. El diámetro primitivo es el módulo multiplicado por los dientes. Para dos ruedas del mismo módulo la separación nominal entre centros es la mitad de la suma de sus diámetros primitivos.
3. **Articular dos cuerpos.** Selecciona el fijo y luego, con ⌘ + clic, el móvil. Elige **Combinar → Articulación → Giro** o **Deslizamiento**. Selecciona X, Y o Z. El giro admite un pivote desplazado en mm respecto al centro de la caja envolvente del fijo. El deslizamiento parte de la posición inicial del móvil. Configura los límites y la posición en grados o milímetros. Previsualiza y aplica. Vuelve a la operación en el historial para cambiar la posición. El eje se expresa en coordenadas globales y sigue el desplazamiento del centro de la referencia al regenerar.
4. **Revisar el montaje.** La reproducción no detiene el movimiento al colisionar. Usa **Combinar → Comprobar interferencia** para revisar una posición. Los documentos con engranajes o articulaciones requieren esta compilación o una posterior.

### Probar una transmisión

Abre **Archivo → Abrir ejemplo de transmisión**. La app carga una copia sin título de `examples/Transmision.otriform`. En el inspector o en **Vista**, elige **Simular mecanismo → Reproducir**. Con 12 RPM de entrada, las ruedas de 20, 40 y 24 dientes giran a 12, −6 y 10 RPM. El signo indica el sentido. La órbita de las bolas del rodamiento de ejemplo es de 4,4 RPM.

* **Acoplar.** Crea dos engranajes del mismo módulo. En Historial selecciona la motriz y añade la conducida con ⌘ + clic. Abre **Combinar → Acoplar engranajes**. Define la orientación de la línea entre centros en XY (0° hacia +X, 90° hacia +Y). Al previsualizar, Otriform alinea las bases y calcula la separación y la fase de los dientes. Aplica y usa la salida como motriz de la siguiente etapa. La velocidad de salida es la velocidad de entrada multiplicada por −Z₁/Z₂. Modifica las operaciones de origen para cambiar los dientes o mover el tren. Mantén los ejes paralelos a Z.
* **Rodamiento.** En **Crear → Componentes mecánicos → Rodamiento de bolas**, ajusta los diámetros, ancho y número de bolas. Es un componente compuesto de dos aros ranurados y esferas sin jaula. Se exporta completo en STEP o STL. Usa **Archivo → Abrir** para recuperar todos los sólidos del STEP. La animación muestra la órbita ideal de las bolas con el aro exterior fijo, sin resolver su giro individual. Los rodamientos independientes toman las RPM de entrada.
* **Reproducción.** Ajusta la entrada entre 1 y 120 RPM, pausa, invierte o reinicia. Las articulaciones oscilan entre sus límites con un ciclo por vuelta. Cerrar el simulador conserva el documento y su historial. La exportación utiliza la geometría aplicada, no el fotograma animado. No se calculan rozamiento, cargas ni colisiones continuas.

## Trabajar con varios cuerpos

1. Crea una caja de 60 × 40 × 10 mm. Elige **Transformar → Duplicar** y escribe 30 mm en X, con Y, Z y giro a cero. Usa **Previsualizar** y después **Aplicar**.
2. Haz clic en el primer cuerpo y usa **⌘ + clic** en el segundo, en el visor o en **Historial**. Los números del historial identifican los cuerpos visibles. En una resta, el primero es la base.
3. Elige **Combinar → Unir**. Comprueba que el resultado mide 90 × 40 × 10 mm y tiene 36 000 mm³. Deshaz con **⌘Z** y prueba **Intersección**. La zona común tiene 12 000 mm³. Si el resultado queda vacío o contiene varios sólidos, Otriform conserva el modelo previo.
4. Para mover varios cuerpos juntos, selecciónalos y usa **Transformar → Mover y girar**. Cada cuerpo gira sobre su propio centro de envolvente alrededor del eje global elegido y después se desplaza en milímetros. Un solo **⌘Z** revierte todo el lote.

Pulsa una cara del cubo para alinear la cámara. En **Vista** puedes ajustar el encuadre, alternar las aristas y las cotas del cuerpo seleccionado u ocultar los paneles. Las cotas corresponden a la envolvente en los ejes globales. Las dimensiones proyectadas demasiado cortas se consultan en **Mediciones**. **Acabado** cambia el aspecto visual en el documento, sin modificar la geometría ni asignar propiedades físicas.

## Redondear, achaflanar y vaciar

En **Detalles** (icono de cubo transparente) puedes modificar un cuerpo a la vez. El inspector muestra el alcance de la operación antes de aplicarla.

- **Una arista**. Mantén ⌥ y haz clic dentro de la pieza, muy cerca del borde. Comprueba el número de arista en el inspector. Elige **Redondear** para definir el radio o **Chaflán** para definir la distancia simétrica.
- **Contorno de una cara**. Haz clic en la cara y elige la operación en la sección de contorno. Incluye los bordes de los orificios de esa cara. Open CASCADE puede prolongar la operación por aristas tangentes.
- **Cuerpo completo**. Usa **Redondear todas** o **Chaflán en todas**. Si la medida es demasiado grande, prueba una menor o limita la selección.
- **Dos medidas en una arista**. **Redondeo variable** y **Chaflán de dos distancias** aparecen al elegir una arista. La [guía de sólidos](docs/Modelado-solidos.md) explica qué aristas sirven.
- **Desmoldeo**. Con una cara plana elegida, inclina las paredes que la rodean. La [guía de sólidos](docs/Modelado-solidos.md) explica cómo elegirlas.
- **Nervadura**. Con una cara plana elegida y un trazado abierto dibujado, levanta una pared unida a la pieza. La [guía de sólidos](docs/Modelado-solidos.md) explica las opciones.
- **Patrón de operaciones**. Repite una perforación, un corte, un relieve o una nervadura en línea, en círculo, sobre una curva o en simetría. Está en la [guía de sólidos](docs/Modelado-solidos.md).
- **Barrido libre y transición guiada**. Una sección cualquiera a lo largo de una trayectoria, y un sólido por varias secciones que respeta guías. Están en la [guía de sólidos](docs/Modelado-solidos.md).
- **Vaciado**. Selecciona la cara que quieres retirar y elige **Vaciar por la cara seleccionada**. Introduce el espesor de pared en mm. En una caja de 60 × 40 × 10 mm, abrir la cara superior con 2 mm de espesor deja una cavidad de 56 × 36 × 8 mm y un volumen de material de 7 872 mm³.

Usa **Previsualizar** y **Aplicar**. Puedes cambiar la medida desde **Historial** o deshacer con ⌘Z. Si una operación falla, se conserva el modelo anterior. Si una cara o arista desaparece o tiene varias coincidencias, **Historial** marca el paso y sus dependientes. Elige la referencia correcta en el visor, revisa la vista previa y aplica la reparación.

## Diseñar con el asistente

Pulsa **Asistente** y conecta tus cuentas en los ajustes del chat. Después, el menú de la caja de escritura reúne los modelos de todas las cuentas conectadas: elige uno para cada mensaje, también a mitad de una conversación. El menú de al lado fija cuánto razona; más nivel tarda y consume más.

| Proveedor | Conexión | Coste |
|---|---|---|
| ChatGPT | Inicio de sesión en el navegador mediante Codex. Otriform usa el de `ChatGPT.app` o el que elijas. Si el navegador no vuelve a Otriform, pulsa **Usar código**. | Según tu plan |
| Claude | Inicio de sesión en la página de Claude mediante tu Claude Code, versión 2.1.358 o posterior | Según tu plan |
| Claude (API) | Clave personal de la API de Anthropic, guardada en el Llavero | Facturación por consumo |
| Apple Intelligence | Modelo local, sin cuenta | Ninguno |

Prueba «Crea una placa de 80 × 50 × 10 mm con cuatro agujeros», responde a las medidas que falten y revisa el resultado en el visor. **Aplicar** añade todas las operaciones y `⌘Z` las deshace juntas. Cada propuesta caduca a los dos minutos y se descarta si cambia la pieza. Solo puede haber una propuesta pendiente, sea del chat o de MCP.

En una placa nueva, prueba «Define ancho = 60 mm y vincula el ancho de la placa a esa variable. Guarda la configuración Normal, crea Grande y cambia el ancho a 90 mm en Grande». Después pide «Activa Normal». La vista previa muestra también los cambios de configuración y los pasos que quedan inactivos al suprimir otro. Si una referencia es ambigua, selecciona la cara o arista en el visor antes de repetir la petición.

Las conversaciones se guardan en este Mac, en `~/Library/Application Support/Otriform/Chats`, y aparecen en la portada del chat y en el botón del reloj. Ahí puedes buscarlas, retomarlas o eliminarlas. Al cambiar de documento empieza una nueva. Si retomas una con otra pieza abierta, el asistente trabaja sobre la pieza actual. Antes del primer envío a cada proveedor externo, Otriform pide confirmación. Envía los mensajes, las operaciones, las medidas, la selección, las variables, las fórmulas y las configuraciones. No envía el archivo ni su nombre.

Para dar una referencia, pulsa **+**, arrastra archivos al chat o pega una imagen con `⌘V`. Admite imágenes, PDF y archivos de texto, hasta diez por mensaje; cada página de un PDF cuenta como una imagen. Otriform reduce las imágenes a 2000 píxeles, les quita los metadatos y pide otra confirmación la primera vez que envía adjuntos a un proveedor. El asistente recibe el contenido y el nombre del archivo, no su ubicación ni acceso a tus carpetas. Los adjuntos se guardan con la conversación. Apple Intelligence no los lee. Los archivos STEP se abren con **Archivo → Importar STEP**.

Puedes pedir un objeto completo, por ejemplo «diseña un soporte para el móvil» o «hazme una polea con cinco radios». El asistente elige medidas razonables y te dice cuáles. Dispone de primitivas, perfiles con arcos y huecos, revolución, transición, barrido, relieves, patrones, booleanas, engranajes, rodamientos, tornillería, chapa, materiales y edición o borrado de lo existente. No crea roscas a medida, texto, superficies libres ni articulaciones. Si el motor rechaza una propuesta, el modelo recibe el motivo y tiene dos intentos más, que cuentan en tu consumo.

**Con tu suscripción de Claude**, elige **Claude** y pulsa **Iniciar sesión…**. Otriform ejecuta sin modificar el Claude Code que ya tienes instalado, en `~/.local/bin`, Homebrew o la extensión de VS Code. Claude Code abre el navegador, guarda la cuenta y responde. Otriform no ve ninguna credencial. Anthropic [no permite](https://code.claude.com/docs/en/legal-and-compliance#authentication-and-credential-use) que otras apps ofrezcan su propio acceso con Claude.ai ni intermedien las credenciales. Antes de distribuir Otriform a otras personas con esta función, revisa esas condiciones o consulta a Anthropic.

El asistente nombra cada paso y cada propuesta. En **Historial**, una propuesta aparece como un grupo plegado que muestra solo sus piezas; pulsa el título para ver todos los pasos. Para poner nombres a un diseño anterior, pide «renombra los pasos del historial según lo que representan». Los documentos guardados con esta versión no se abren en versiones anteriores de Otriform.

El catálogo y su guía están en `app/OperationCatalog.swift`. El helper MCP compila el mismo archivo.

Codex se ejecuta con una configuración propia en `~/Library/Application Support/Otriform/Codex`, sin acceso a la terminal, a tus archivos ni a tus herramientas personales. Claude Code tiene la suya en `~/Library/Application Support/Otriform/Claude`, sin herramientas. Con **Automático**, cada uno usa el modelo predeterminado de tu plan. La lista de ChatGPT viene de tu cuenta; en Claude, tu plan decide qué modelos responden. Claude (API) empieza con `claude-opus-5-6`. Opus 5.6 y Fable 5.2 exigen una retención de datos de 30 días, así que una organización con retención cero recibirá un error.

## Conectar un cliente MCP

Registra el servidor una sola vez. En Otriform usa **MCP → Copiar comando para Claude Code** y pega el comando en la terminal:

```sh
claude mcp add --scope user otriform -- '/ruta/absoluta/Otriform.app/Contents/Helpers/otriform-mcp-server'
```

Para Codex, añade esto a `~/.codex/config.toml`. Otros clientes stdio usan la misma ruta como comando, sin argumentos.

```toml
[mcp_servers.otriform]
command = "/ruta/absoluta/Otriform.app/Contents/Helpers/otriform-mcp-server"
```

Después, cada vez que quieras diseñar, usa **MCP → Autorizar documento actual** y pide la pieza en el cliente. Si la sesión caduca, vuelve a autorizar. No hace falta reiniciar el cliente. Si mueves `Otriform.app`, registra la ruta nueva.

Otriform guarda las credenciales de la sesión en `~/Library/Application Support/Otriform/mcp.json`, legible solo por tu usuario, y borra el archivo al revocar. El helper lo lee en cada llamada. Las variables `OTRIFORM_SOCKET` y `OTRIFORM_TOKEN` siguen disponibles y tienen prioridad.

La sesión autoriza el documento activo durante un máximo de 30 minutos y 200 llamadas. Cambiar de documento o usar **Revocar sesión** invalida el acceso. Cada propuesta puede incluir hasta 60 operaciones y caduca a los dos minutos. Otriform muestra la previsualización y pide aprobación en la app. Para exportar, Otriform indica el número de cuerpo y el formato, abre el selector de destino y vuelve a comprobar la autorización al cerrarlo. La selección del editor se conserva.

Con un cliente conectado, prueba «Crea una placa de 80 × 50 × 10 mm con cuatro agujeros pasantes Ø6 mm, con los centros a 10 mm de los bordes». El volumen esperado es 38 869.03 mm³. La prueba con Codex usa las operaciones de `tests/plate.json`. También admite `transform`, con desplazamientos `dxMm`, `dyMm`, `dzMm`, eje `axis` (X, Y o Z), giro `degrees` y opción `copy`. Las operaciones `union`, `intersect` y `subtract` reciben `target` y `tool`.

Para los detalles, consulta `get_document_summary` después de seleccionar en Otriform. Usa `selectedBodyId` como `target`. En `fillet` (`radiusMm`) y `chamfer` (`distanceMm`) indica solo uno entre `edgeNumber`, `faceNumber` o `allEdges: true`. En `shell` indica `faceNumber` y `thicknessMm`. Los números empiezan en 1.

Consulta `list_features` para obtener el estado del historial y usa su revisión como `baseRevision`. Si cambia, vuelve a consultar el documento antes de usar números de cara o arista.

- `set_variables` sustituye la tabla completa de la configuración activa. Incluye las variables que quieras conservar en `variables`, una por línea.
- `set_formula` vincula una medida del paso `target` mediante `parameter` y `expression`. Una expresión vacía conserva el valor actual y quita el vínculo. Las fórmulas se comparten entre configuraciones.
- `set_suppressed` suprime el paso `target` con `suppressed: true` y lo reactiva con `false`.
- `create_configuration` crea y activa una copia, `activate_configuration` cambia de variante y `rename_configuration` renombra la activa. Las tres reciben `name`. Para `delete_configuration`, indica el nombre que vas a eliminar y en `replacement` la variante que se activará si eliminas la actual. Usa una cadena vacía si eliminas otra.

## Verificación

Para probar solo el motor C++ sin compilar la app, ejecuta desde la raíz del proyecto

```sh
cmake -S engine -B build/engine -DCMAKE_PREFIX_PATH="$(brew --prefix opencascade)" -DBUILD_TESTING=ON
cmake --build build/engine --parallel
ctest --test-dir build/engine --output-on-failure
```

La prueba `engine-unit` comprueba los límites de entrada y el manejo de errores de la API C. La prueba `engine` combina operaciones geométricas, selección de caras y aristas desde la malla e intercambio de archivos.

`scripts/build-app.sh --test` comprueba medidas analíticas, extrusiones en los tres planos, entradas inválidas, ida y vuelta STEP/B-Rep, persistencia del modelo, historial y las propuestas MCP. Si el helper está compilado, también verifica la negociación MCP, el catálogo y una consulta a través del socket Unix.

Las pruebas generan y verifican los archivos STL, STEP y B-Rep en una carpeta temporal que se borra al salir. Para conservar una placa de referencia, ejecuta explícitamente este comando después de compilar.

```sh
build/engine/otriform-check build/reference
```

Ese comando deja los tres formatos en `build/reference`.

Para incluir el cliente MCP de Codex, compila primero el helper y ejecuta lo siguiente con `codex` en el PATH.

```sh
OTRIFORM_TEST_CODEX=1 scripts/build-app.sh --test
```

La prueba inicia `codex app-server` con una configuración temporal y un hilo efímero. Se verificó con Codex CLI 0.179.0-alpha.5.1 y 0.180.0-alpha.5. Consulta la revisión, solicita la placa de cuatro agujeros, comprueba el volumen y descarta la propuesta. No envía un prompt a un modelo. Las pruebas Swift cubren por separado la aprobación de un lote, la edición del espesor, una revisión obsoleta, la revocación y el análisis de cierre y dimensiones.

### Resultados en el Mac de desarrollo

- El flujo automatizado de `Workspace` creó el boceto, extruyó, perforó, cambió el ancho, deshizo y rehízo. Volvió a 60 mm para guardar y reabrir, exportó STEP y STL y recuperó el sólido importado después de eliminar el STEP temporal. Un fallo de apertura o guardado conservó los cambios. Abrir otra copia con el mismo identificador revocó la sesión MCP.
- `tests/stl_check.py` verificó los dos STL. Bambu Studio 02.06.00.51 laminó el STL exportado por `Workspace` sin advertencias con A1, boquilla de 0,4 mm, PLA Basic, capas de 0,20 mm y relleno del 15 %. Estimó 50 capas, 21 min 23 s y 10,34 g. Falta imprimir y medir la pieza.
- La firma del ZIP extraído en una carpeta local pasó `codesign --verify --deep --strict`. En la carpeta sincronizada aparecieron atributos de Finder que impidieron esa verificación. Se abrió la ventana principal y se comprobó la inicialización de Metal. Queda pendiente recorrer los controles y diálogos de principio a fin.
- Las pruebas automáticas cubren materiales, vista explosionada, grados de libertad, dos pliegues, barras 1D, superficies y recorrido CAM. Sus menús y diálogos todavía no se han probado a mano en la app.
