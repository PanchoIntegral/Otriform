# Fase 28 · Aceptación y regresiones

## 28-E5, 28-E6 y 27.12 · `ea9e876`

**Resultado: aprobadas** en lo automatizado. El código de la app es el de `5712855`, sin cambios: solo se corrigieron y añadieron pruebas. **No es un dictamen independiente del todo:** la misma sesión corrigió las pruebas de la 28.26 y validó. Faltan las pruebas manuales.

### Hallazgos en `5712855`

| | Fallo | Estado |
|---|---|---|
| G1 | `dc6cdbb` había sustituido las dos llamadas a `checkMetalSheet` por `_ = 0`, así que la suite no miraba la hoja de Metal | Restaurado en `456203f`. Pasa |
| G2 | `checkAgentContext` (28.26) no pasaba: abría un documento con dos longitudes distintas en un lado, que la app rechaza con razón, y otro con un boceto sin contorno propio | Corregida la prueba en `8f95208`. Pasa |

### Verificado

| Comprobación | Resultado |
|---|---|
| Motor, `otriform-check`, STL | Aprobado |
| Las 52 comprobaciones de la app, con MCP y Codex, en cinco procesos a la vez | Aprobado, con `checkMetalSheet` |
| Firma y `tests/async_frames.py` | Aprobado; 0 fuera de marco (app 122, helper 1012, pruebas 309) |
| Criterios de la 28-E5 | Aprobados los seis |
| `tests/Path3DRegressionChecks.swift` | Igual que el barrido plano en los tres planos; girada, movida y al revés; tramos a 10 mm con radio 4,8 y 5,2; fórmula en el radio; unión y STEP; la cara del extremo se conserva; 60 ediciones (53 aceptadas) iguales al cálculo completo |
| `tests/ClosingJourneyChecks.swift` (27.12 y 28.28) | Documento de versión 7: abrir, perder una arista, reparar, variables, dos configuraciones, trayectoria 3D, deshacer, guardar, reabrir y STEP |

Un rechazo por curvatura se contrastó con un cálculo aparte: el mínimo era 1,968 mm y el radio pedido, 2.

La suite se repartió con una copia de `tests/WorkspaceChecks.swift` que solo añade el filtro. No se repitió en un solo proceso con `scripts/build-app.sh --test`.

### Omitido

Interfaz a mano, teclado y VoiceOver; asistente con modelo real; STEP en una aplicación externa. La lista está en `README-ESTADO.md`.

## 28-E4, quinta validación · `83cfebe`

**Resultado: aprobada** en lo automatizado. F8 está corregido y su comprobación no cambió. La entrega no puede cerrarse sin las pruebas manuales omitidas.

| Comando | Resultado |
|---|---|
| `cmake` + `ctest`, `swift build` del MCP | Aprobado |
| `scripts/build-app.sh --test`, con y sin `OTRIFORM_TEST_CODEX=1` | Falla solo en `checkMetalSheet` (**bloqueada**, pantalla) |
| Copia de `tests/` sin esa llamada, con Codex | Aprobado completo, regresiones 28.05 a 28.20 (F1 a F8) incluidas |
| `codesign`, `tests/async_frames.py` | Aprobado; 0 fuera de marco |
| Documentos anteriores (46) | No repetido: el cambio no toca la regeneración |

### Verificado

- 840 casos (60 splines por 14 operaciones): ninguna exportación antes correcta se rechaza y no hubo cierres. De los 4 de F8, 2 se exportan bien y 2 se rechazan.
- La importación usa el mismo código de antes, movido a `bodyFromSTEP`.
- Un STEP con dos cuerpos con splines exportados por la app se abre con los dos, cada uno con su marca y su volumen.

### Límites que basta documentar

- 10 de las 840 operaciones no se pueden exportar a STEP (redondeo o chaflán en revoluciones de 90° y tapas): se rechazan con mensaje. Corrige la cifra de 11 de la cuarta validación, que eran 8.
- 13 de 732 cuerpos reimportados de un STEP aceptado no se pueden volver a exportar a STEP. Es un rechazo con mensaje; escribirlos sin comprobación daba un fichero ilegible o con otro volumen.
- La comprobación compara solo el volumen (leído en el código).
- Siguen los límites anteriores: barridos reimportados, splines de 1 o 2 puntos sin marca, sin vaciado, mallador lento.

### Omitido

Interfaz a mano, teclado y VoiceOver; asistente con modelo real; STEP en una aplicación externa.

## 28-E4, cuarta validación · `cb2c02c`

**Resultado: devuelta** por F8. Las comprobaciones de F7 pasan y no cambiaron, pero la exportación todavía puede escribir sin aviso un STEP que la app lee como otro cuerpo.

| Comando | Resultado |
|---|---|
| `cmake` + `ctest`, `swift build` del MCP | Aprobado |
| `scripts/build-app.sh --test`, con y sin `OTRIFORM_TEST_CODEX=1` | Falla solo en `checkMetalSheet` (**bloqueada**, pantalla) |
| Copia de `tests/` sin esa llamada y sin F8, con Codex | Aprobado completo, regresiones 28.05 a 28.20 (F1 a F7) incluidas |
| Documentos anteriores (46) | No repetido: el cambio no toca la regeneración |
| `codesign`, `tests/async_frames.py` | Aprobado; 0 fuera de marco |
| Dependencias del paquete | `libTKShHealing` va dentro de la app; ninguna biblioteca apunta fuera |

### Fallo que bloquea

**F8 · Alta. STEP exportado sin aviso que Otriform importa como una fracción del cuerpo.**
1. Extruye 8 mm la spline cerrada de 16 puntos de la regresión F8.
2. Redondeo de 0,5 mm en la cara 3, exporta STEP e impórtalo: 1140 mm³ en lugar de 23004 (queda la tapa, de z = 7,5 a 8). Con otra forma, 1064 en lugar de 21495.

Causa probable, deducida del código: la comprobación de `exportSplines` mide todo lo que devuelve el lector (`OneShape`), y `fx_import` se queda con el primer sólido (`checked`). Comprobar con la misma lectura que usa la importación lo cubriría. En 60 splines cerradas al azar ocurre en 4 casos (3 con redondeo en la cara 3 y 1 en la otra tapa). Igual antes de `cb2c02c`.

### Verificado de `cb2c02c`

840 casos (60 splines por 14 operaciones), cada uno en su proceso, comparando con el motor de `6664d81`:
- Ninguna exportación antes correcta se rechaza y no hubo cierres.
- Redondeos y chaflanes que antes salían ilegibles o mal, ahora se leen bien, salvo F8.
- 11 casos que antes daban un STEP ilegible ahora se rechazan con mensaje.
- Rechazo forzado: el fichero anterior queda intacto y no queda `.comprobando`, también con destino carpeta o inexistente. La app exporta a una carpeta temporal y escribe el destino de forma atómica solo si no hay error.

### Límites que basta documentar

- Los 11 rechazos de arriba (redondeo o chaflán en revoluciones de 90° y tapas) dejan STL como única salida.
- Barridos reimportados: 13 de 49 difieren entre 0,1 % y 0,5 %, como ya estaba anotado.
- Siguen los límites de la tercera validación, salvo «Elegir otra cara», que ya no se ofrece (leído en el código).

### Omitido

Interfaz a mano, teclado y VoiceOver; asistente con modelo real; STEP en una aplicación externa. **La entrega no puede cerrarse sin ellos.**

## 28-E4, tercera validación · `6664d81`

**Resultado: devuelta** por F7, que ya estaba en la entrega y las dos validaciones anteriores no vieron. F4, F5 y F6 están corregidos: sus comprobaciones pasan y no cambiaron.

| Comando (antes de añadir F7) | Resultado |
|---|---|
| `cmake` + `ctest`, `swift build` del MCP | Aprobado |
| `scripts/build-app.sh --test`, con y sin `OTRIFORM_TEST_CODEX=1` | Falla solo en `checkMetalSheet` (**bloqueada**, pantalla) |
| Lo mismo con una copia de `tests/` sin esa llamada, con Codex | Aprobado completo, regresiones 28.05 a 28.20 (F1 a F6) incluidas |
| `codesign`, `tests/async_frames.py` | Aprobado; 0 fuera de marco |
| Documentos anteriores (46) | Idénticos a `main` `6896666` |

### Fallo que bloquea

**F7 · Alta. El STEP de un redondeo o chaflán sobre una spline cerrada sale mal.**
1. Extruye 8 mm la spline cerrada de 18 puntos de las regresiones.
2. Redondeo de 0,5 mm en la cara 3 y exporta STEP: Otriform no puede importarlo («El resultado B-Rep no es válido»). Con chaflán importa, pero mide 23116 en lugar de 22689 mm³ y su malla 20631.

En 40 splines cerradas al azar: redondeo, 35 de 38 no se pueden leer o miden mal; chaflán, 24 de 39. Con lados rectos o un solo lado spline, 0 de 160. Igual con el motor de `d1c304d`. No se probó en otro CAD. La exportación no avisa.

### Límites que basta documentar

- **Barrido con spline reimportado desde STEP:** se mide con la integración por defecto, como cualquier STEP con superficies libres en `main`. En 44 barridos: mediana 0,04 %, percentil 90 0,75 %, máximo 18 % (tubo fino, 23 puntos); 17 superan el 0,1 %. El documento original mide bien. Conviene corregirlo.
- **Splines de 1 o 2 puntos y barridos reimportados** pierden la marca y se dejan vaciar. No hubo ningún cierre: 102 vaciados correctos sobre las formas generadas y 120 formas al azar, cada caso en su propio proceso.
- Ningún cuerpo con splines se vacía, aunque la resta haya quitado toda la parte curva.
- El panel del paso detenido por este motivo ofrece «Elegir otra cara», que no lo resuelve (leído en el código, no probado en la app).
- Con caras libres se usa el mallador lento. Revolución de 90° de 64 puntos con chaflán: 25 s, fuera del hilo principal. La revolución cerrada sigue en 5,4 s.
- 808 casos al azar: 4 mallas abiertas (2 redondeos y 2 barridos finos), con el mallador de siempre.

### Omitido

Interfaz a mano, teclado y VoiceOver; asistente con modelo real; STEP en una aplicación externa. **La entrega no puede cerrarse sin ellos.**

## 28-E4, segunda validación · `d882804`

**Resultado: devuelta** por F4, F5 y F6. F1, F2 y F3 de la primera validación están corregidos y sus comprobaciones no cambiaron.

Equipo: Apple M5, macOS 27.2.

| Comando (sin F4 a F6) | Resultado |
|---|---|
| `cmake` + `ctest`, `swift build` del MCP | Aprobado |
| `scripts/build-app.sh --test`, con y sin `OTRIFORM_TEST_CODEX=1` | Falla solo en `checkMetalSheet`: «La hoja de Metal se ve vacía» (**bloqueada**) |
| Lo mismo con una copia de `tests/` sin esa llamada, con Codex | Aprobado completo, regresiones 28.05 a 28.20 (F1 a F3) incluidas |
| `codesign --verify --deep --strict` | Aprobado |
| `tests/async_frames.py` (app, helper, pruebas) | 0 fuera de marco |
| Documentos anteriores (46) | Idénticos a `main` `6896666` (volumen a 6 decimales, vértices de malla y detenciones) |

Las regresiones nuevas F4, F5 y F6 se comprobaron aparte, compilando `tests/SplineRegressionChecks.swift` con la app: las tres fallan. Con F6 la suite termina con fallo de segmentación y no llega a las pruebas posteriores de MCP.

Corregido y verificado: 128 puntos (130 polos) se construyen; «Eliminar punto» se desactiva cuando dejaría el contorno sin área; revolución cerrada de 64 puntos en 5,4 a 5,7 s fuera del hilo principal, 1,07 millones de vértices (**límite documentado**, no fallo).

### Fallos

**F4 · Alta, introducido por `d882804`. La malla de los barridos con spline no corresponde al cuerpo.**
1. Trayectoria de (0, 0) a (200, 0) en spline con 9 puntos a u = 20, 40 … 180 y v alternando −8 y 8.
2. Barrido de radio 3. El cuerpo mide 7508 mm³ y su malla 6726 mm³ (10 % menos).

En 55 barridos al azar: 55 con la malla entre 10 % y 38 % por debajo del cuerpo, varios además abiertos. Con el motor de `d1c304d`, 3 (abiertos o un 4 % por debajo). Afecta al visor y a lo que lee la malla (`isClosedMesh`, imprimibilidad). La exportación STL usa el mallador anterior. Extrusiones, revoluciones, huecos y booleanas con splines salieron cerradas.

**F5 · Media, introducido por `d882804`. Un sólido con splines reimportado mide mal.**
1. Rectángulo 300 × 100 con el lado inferior en spline de 64 puntos alternando v = −1 y −3; extruir 5.
2. Exporta STEP e impórtalo: 151624 mm³ en lugar de 152971 (−0,9 %). En revoluciones onduladas, hasta +1,8 %, y el mallado tarda hasta 26 s.

La marca `spline` del sólido no sobrevive a STEP ni a B-Rep, y los importados usan la integración por defecto. En `d1c304d` medían bien. Decidir cómo conservar esto sin cambiar los importados antiguos.

**F6 · Alta, ya estaba en `d1c304d` (la primera validación no lo vio). Vaciar una extrusión de spline puede cerrar la app.**
1. Extruye 8 mm la spline cerrada de 18 puntos de `tests/SplineRegressionChecks.swift`.
2. Vaciado de 0,5 mm abriendo la cara 3 (una tapa). Fallo de segmentación en `BRepOffset_Tool::Inter3D`.

La misma forma con lados rectos se vacía. Con las coordenadas redondeadas a 2 decimales no falla, y otras splines dan «No se pudo vaciar».

### Observaciones

- Dos redondeos de 808 casos dejan la malla abierta, igual que con el motor de `d1c304d`.

### Omitido

Interfaz a mano, teclado y VoiceOver; asistente con modelo real; STEP en una aplicación externa. **La entrega no puede cerrarse sin ellos.**

## 28-E4 · `e68933e`

**Resultado: devuelta** por F1, F2 y F3. Regresiones en `tests/SplineRegressionChecks.swift`, al final de la suite (fallan las cinco comprobaciones).

Equipo: Apple M5, macOS 27.2.

| Comando (sin las regresiones nuevas) | Resultado |
|---|---|
| `cmake` + `ctest`, `swift build` del MCP | Aprobado |
| `scripts/build-app.sh --test` | Aprobado completo, incluido `checkMetalSheet` |
| `OTRIFORM_TEST_CODEX=1 scripts/build-app.sh --test` | Falla solo en `checkMetalSheet`: «La hoja de Metal se ve vacía» (**bloqueada**) |
| Lo mismo con una copia de `tests/` sin esa llamada | Aprobado completo, con cliente MCP de Codex |
| `codesign --verify --deep --strict` | Aprobado |
| `tests/async_frames.py` (app, helper, pruebas) | 0 fuera de marco |

### Criterios de la sección 7

| Criterio | Estado |
|---|---|
| La interpolada pasa por sus puntos | Aprobado (1e-9) |
| G0, G1 y G2 numéricos | Aprobado: recta, arco y spline contra spline, a escalas 0,01, 1 y 50; costura cerrada; 4 uniones G2 tras arrastrar punto y vértice e insertar. G0 ≤ 6e-14 mm, dirección ≤ 3e-8, curvatura relativa ≤ 2e-8 |
| Un perfil cerrado con splines se extruye | Aprobado hasta el rendimiento y el límite de puntos (F1, F2) |
| Un punto de control regenera lo dependiente | Aprobado (suite) |
| Guardar y reabrir conserva curva y restricciones | Aprobado (suite) |

### Volúmenes contra cálculo independiente

Área y centroide por muestreo de 4000 puntos por lado (Pappus para revolución), longitud por muestreo en barrido. Error relativo: extrusión, dos lados, revolución de 90° y 360°, hueco spline, resta, taladro, reflejo, relieve y saliente ≤ 2e-6; barrido con radios 0,5, 2 y 8 mm ≤ 6e-7. STEP exportado y reimportado con el mismo motor: 3512,799958 contra 3512,799480 mm³, con 5 `B_SPLINE_CURVE_WITH_KNOTS`.

Rechazados con mensaje: cruces, lazos, toque, cúspide, retroceso colineal, ocho, área nula, polos repetidos, colisión del barrido y proyección de una cara con spline.

### Fallos

**F1 · Alta. El rendimiento con muchas splines congela la app.** Medidas en `FASE-28-RENDIMIENTO.md`.
1. Rectángulo 300 × 100; convierte el lado inferior en spline con 64 puntos alternando v = −1 y −3.
2. Abre una operación sobre él: la lista de regiones (`regionChoices`, hilo principal, en el cuerpo de la vista) tarda 0,58 s; con 126 puntos, 5,4 s. Extruir: 2,1 s y 23 s.
3. Spline cerrada de 64 puntos (radio 100 ± 3, centro u = 200): revolución de 360°, 93 s. La misma forma con 64 arcos, 1 s.

Causas observadas: comparación por parejas de todos los trozos sin descarte por cajas (`simple` en `profiles.cpp`), `regionChoices` sin atajo para un solo contorno, y el mallado de las superficies B-spline.

**F2 · Media. El editor acepta 127 y 128 puntos de spline que el motor rechaza.** El boceto admite 128 (contrato), pero un lado son `puntos + 2` polos y el motor admite 128. Con 127 puntos en un lado (126 en una cerrada de un vértice), «Aplicar» falla con «necesita entre grado + 1 y 128 polos».

**F3 · Media. «Eliminar punto» deja un boceto inválido.**
1. Contorno de dos puntos: un lado spline con 1 punto y otro recto.
2. Elimina P2. Queda un vértice con una spline de 1 punto, que vuelve a P1 sin área.
3. «Aplicar» sigue activo y falla con «El perfil necesita entre 3 y 128 vértices». Deshacer lo recupera.

### Observaciones (no bloquean)

- Documentos anteriores (46) contra `main` `6896666`: mismas detenciones y mallas del mismo tamaño; 39 con el mismo volumen y 7 distintos, hasta 0,19 mm³ (9e-6 relativo), porque la integración nueva se aplica a cualquier B-spline. En `cilindro-tumbado` el valor nuevo (6142,212434) está más cerca del analítico (6142,212371) que el de `main` (6142,194045). Si el criterio es «idénticos», hay que decidirlo y anotarlo.
- `fx_overlap` (interferencia) conserva la integración por defecto: 3512,04 contra 3512,80 mm³ en un cuerpo con spline.

### Omitido

Interfaz a mano, teclado y VoiceOver (no se pidió control de pantalla); asistente con modelo real; STEP en una aplicación externa. **La entrega no puede cerrarse sin ellos.**

## 28-E3, segunda validación · `6106277`

**Resultado: aprobada**, con una observación media (F3) y una prueba obligatoria pendiente: la interfaz a mano (omitida). Según la sección 13, la entrega no puede declararse cerrada hasta ejecutarla.

Equipo: Apple M5, macOS 27.2.1. Pantalla desbloqueada.

| Comando | Resultado |
|---|---|
| `cmake` + `ctest`, `swift build` del MCP | Aprobado |
| `OTRIFORM_TEST_CODEX=1 scripts/build-app.sh --test` | Aprobado completo, incluido `checkMetalSheet` |
| `codesign --verify --deep --strict` | Aprobado |
| `tests/async_frames.py` (app, helper, pruebas) | 0 fuera de marco |
| Documentos anteriores (46) | Mismos cuerpos, volúmenes y dimensiones que `main` `b520d7f` |

F1 y F2 corregidos. La corrección no tocó `tests/ProjectionRegressionChecks.swift` y en `tests/ProjectionChecks.swift` solo añade comprobaciones.

### Detenciones más estrictas

Cada cara y arista, en los tres planos, comparada con `686c75a`. Sin detenciones: redondeo, chaflán, patrón de taladros, unión, resta, intersección, revolución, cilindro y reflejo (desplazar, cambiar de plano). Ninguna proyección que antes se podía crear se rechaza ahora. Boceto sobre cara, reasignar, guardar y reabrir: sin fallos en la suite.

### Observaciones

**F3 · Media. Las vistas de canto se detienen aunque la cara o arista sea la misma.** Los extremos del segmento se identifican por las aristas que los alcanzan y esas cambian. Antes seguían. No aplica geometría equivocada, y Reasignar conserva nombres y cotas.
1. Placa 100 × 60 × 5; en un boceto XZ, proyecta la cara superior.
2. Mueve la esquina (100, 60) a (101, 60): el boceto se detiene.

También: arco de una muesca visto de canto (YZ) al mover el agujero de u = 95 a 105; arco cuyo abombamiento cambia de signo; cuerpo girado 37° o 90° visto de canto.

- Reflejar el perfil de origen intercambiando las posiciones de sus puntos detiene 18 de 72 proyecciones que antes seguían.
- Un documento guardado con `686c75a` y proyecciones no se abre («The data couldn't be read because it is missing»). Solo afecta a compilaciones de integración sin aprobar.
- Siguen las observaciones de la primera validación.

## 28-E3 · commit `686c75a`

**Resultado: devuelta.** Fallan F1 y F2. La interfaz a mano queda omitida, así que la entrega tampoco podría cerrarse.

Equipo: Apple M5, macOS 27.2.1. Pantalla desbloqueada.

| Comando | Resultado |
|---|---|
| `cmake` + `ctest` (sección 13) | 2/2 |
| `swift build` del MCP | Aprobado |
| `scripts/build-app.sh --test` | Aprobado completo sobre `686c75a`, incluido `checkMetalSheet` |
| `OTRIFORM_TEST_CODEX=1 scripts/build-app.sh --test` | Aprobado completo sobre `686c75a`; con las regresiones nuevas falla solo en las 10 comprobaciones de F1 y F2 |
| `codesign --verify --deep --strict` | Aprobado |
| `tests/async_frames.py` (app, helper, pruebas) | 0 fuera de marco |
| Documentos anteriores (46) | Mismos cuerpos, volúmenes y dimensiones que `main` `b520d7f` |

### Criterios de la sección 6 (modelo, `tests/ProjectionChecks.swift`)

| Paso | Estado |
|---|---|
| 1 a 4. Placa, proyectar arista, agujero a 10 mm, ancho 150 | Aprobado |
| 5. El agujero conserva los 10 mm | Aprobado (también a 70, 120 y 3000 mm) |
| 6 y 7. Quitar la arista e identificar la referencia perdida | Aprobado: el boceto y lo que depende de él se detienen |
| 8. Reasignar y regenerar | Aprobado |

También aprobados: proyección sobre cara, vistas de canto (cara y arista), círculos, cadena de dos proyecciones (incremental igual que completa), suprimir y reactivar el origen, reordenar (rechazado), deshacer, rehacer, guardar, reabrir y desvincular.

### Fallos, por gravedad

Regresiones en `tests/ProjectionRegressionChecks.swift`.

**F1 · Alta. Las entidades proyectadas cambian de geometría de origen sin avisar.** Se emparejan por orden (contorno, círculo y punto), no por la arista de la que salen. Las cotas pasan a otra pieza de la geometría.
1. Placa 100 × 60 con huecos A (20, 30, radio 5) y B (70, 30, radio 8); extruye.
2. En otro boceto, proyecta el contorno de la cara superior y pon una cota al centro de A.
3. En el primer boceto, elimina el hueco A y vuelve a añadirlo igual.
4. La geometría es la misma, pero el círculo que era A es ahora B y el punto acotado salta de x = 30 a x = 80. Sin paso detenido.

Igual con: quitar A y añadir otro hueco; huecos rectangulares; el asistente al enviar `holesMm` en otro orden; y el contorno exterior (eliminar P1 y añadirlo al final en el mismo sitio gira las esquinas).

**F2 · Alta. Un arco que cruza 180° detiene la proyección.** La misma arista pasa de una a dos piezas en el boceto y se da por otra forma.
1. Placa 100 × 60 × 5; agujero de diámetro 20 con centro en u = 95, v = 30.
2. Proyecta la cara superior (o el arco) en un boceto.
3. Mueve el agujero a u = 105 (o al revés, o de 100 a 97).
4. «La cara proyectada ya no tiene la misma forma». Reasignar da nombres nuevos y pierde las cotas.

### Observaciones (no bloquean)

- La cara lateral de un cilindro vista por su eje escribe dos círculos iguales superpuestos; vista de lado, solo los dos segmentos de las tapas, sin generatrices.
- Eliminar el paso de origen reescribe la referencia hacia lo que había debajo; tras eliminar una extrusión apunta a su boceto y el panel lo muestra como origen. El paso queda detenido y reparable.
- Un cuerpo primitivo (caja, cilindro) proyectado no se puede eliminar sin desvincular antes: «otra operación depende de Caja».
- Un boceto con solo geometría proyectada no se puede aplicar: necesita además un perfil o un hueco.
- El paso de 16 tramos de `follow` no falló en traslaciones, giros, espejos ni cambios de 5 a 3000 mm.

### Omitido

Interfaz a mano (ratón, teclado, VoiceOver): sin control de pantalla; panel y lienzo revisados solo en código. STEP en aplicación externa y asistente con un modelo real.

## 28-E2, segunda validación · `684f208` y `6985ee6`

**Resultado: aprobada**, con una prueba obligatoria pendiente: la interfaz a mano (omitida). Según la sección 13, la entrega no puede declararse cerrada hasta ejecutarla.

Equipo: Apple M5, macOS 27.2.1. Pantalla desbloqueada.

| Comando | Resultado |
|---|---|
| `cmake` + `ctest`, `swift build` del MCP | Aprobado |
| `OTRIFORM_TEST_CODEX=1 scripts/build-app.sh --test` | Aprobado completo, **incluido `checkMetalSheet`** |
| `codesign --verify --deep --strict` (app y copia del zip) | Aprobado |
| `tests/async_frames.py` (app, helper, pruebas) | 0 fuera de marco |
| Documentos anteriores (46) | Mismos cuerpos, volúmenes y dimensiones que `d98080e` |

| Fallo | Estado | Comprobación |
|---|---|---|
| F1 región borrada que construía otra | Corregido | Las dos variantes y borrado punto a punto; `mainName` se conserva al guardar y reabrir; ida y vuelta a auxiliar mantiene el nombre |
| F2 reescritura del asistente | Corregido | Hexágono y octógono se rechazan; los mismos puntos y un perfil simple renombrado se aceptan sin cambiar nombres |
| F3 barrido con varios contornos | Corregido | Paso detenido con mensaje; trayectoria con línea guía y contorno restante siguen barriendo |

Las expectativas de QA no se relajaron: la corrección no tocó `tests/ContourRegressionChecks.swift` y solo añadió comprobaciones a `ConstructionChecks.swift`. Esta validación añade las de guardado, nombres, reescrituras legítimas y barrido.

### Observaciones nuevas (no bloquean)

- Con círculos de construcción y sin contornos adicionales, el asistente tampoco puede cambiar el número de puntos, aunque no haya ambigüedad.
- Las observaciones de la primera validación siguen, salvo la fila 14.2 de `README.md`, ya actualizada.

### Interfaz a mano: omitida

Se abrió `build/Otriform.app` con una carpeta de usuario temporal. En segundo plano no se pueden usar el panel «Abrir» ni el menú desplegable «Boceto», y la solicitud de control de pantalla completa caducó sin respuesta. Quedan sin probar, de E1 y E2: restringir, contornos, regiones, teclado y VoiceOver; también el STEP en una aplicación externa y el asistente con un modelo real.

## 28-E2 · commit `fadd915`

**Resultado: devuelta.** Fallan F1 a F3. Además quedan pendientes `checkMetalSheet` (bloqueada) y la interfaz a mano (omitida).

Equipo: Apple M5, macOS 27.2.1. Pantalla bloqueada (`CGSSessionScreenIsLocked`).

| Comando | Resultado |
|---|---|
| `cmake` + `ctest` (sección 13) | 2/2 |
| `swift build` del MCP | Aprobado |
| `scripts/build-app.sh --test`, con y sin `OTRIFORM_TEST_CODEX=1` | Falla solo en `checkMetalSheet` |
| Copia de `tests/` sin esa llamada, con `OTRIFORM_TEST_CODEX=1` y las regresiones de QA | Pasa todo (incluido el cliente Codex) salvo las 5 comprobaciones de F1 a F3 |
| `codesign --verify --deep --strict` | Aprobado |
| `tests/async_frames.py` (app, helper, pruebas) | 0 fuera de marco |

### Criterios de la sección 5 (tolerancia 0,01 mm³)

| Criterio | Estado |
|---|---|
| Rectángulo 100 × 60 = 6000 mm² | Aprobado |
| Con hueco 40 × 20 = 5200 mm² | Aprobado |
| Extrusión 10 mm = 52 000 mm³ | Aprobado (un sentido y dos) |
| Dos regiones separadas, dos cuerpos | Aprobado, también en la ventana: un solo deshacer, rehacer y reapertura |
| Construcción atravesando el perfil | Aprobado: líneas, punto, círculo y contorno auxiliares no cambian el volumen |
| Contorno autointersectado | Aprobado: rechazo en el principal y en el segundo |
| Eliminar una región usada: paso detenido y reparable | **Fallido** en un caso (F1); el caso directo se detiene, se repara y se deshace |

También aprobados: 6 niveles de anidamiento, círculo entre cuadrados, anillos, contacto en vértice, lado o a 0,0005 mm (rechazado) y holgura de 0,002 mm (dos regiones), recortar y extender en el segundo contorno, restricción entre contornos, revolución y corte por región, máximo de 128 vértices.

Documentos anteriores: los 46 de `examples/` y `tests/referencias/` dan los mismos cuerpos, volúmenes y dimensiones (6 decimales) que `main` `d98080e`.

### Fallos, por gravedad

Regresiones en `tests/ContourRegressionChecks.swift`.

**F1 · Alta. El paso de una región borrada acaba construyendo otra.** La región del contorno principal se identifica por una constante, que hereda cualquier contorno que pase a ser principal.
1. Boceto con dos cuadrados: A (principal, 10 × 10) y B (30 × 10). Extruye A y B por separado.
2. En el boceto, elimina el contorno A. El paso de A se detiene (correcto).
3. En B, activa «Auxiliar» y desactívalo.
4. El paso de A vuelve a funcionar y construye B (3000 mm³ en vez de 1000); el paso de B queda detenido.

Variante: tras el paso 2, «Nuevo contorno» en cualquier sitio; el paso de A lo construye sin avisar.

**F2 · Alta. El asistente puede reescribir un boceto con contornos o construcción y aplicar otra geometría.** Si envía tantos puntos como vértices hay, se reparten por posición entre los contornos anteriores; `keepsContours` no puede fallar entonces.
1. Cuadrado 40 × 40 con un eje auxiliar (6 vértices).
2. Pide cambiar el perfil por un hexágono (`create_polygon` con `resultRef` del boceto y 6 puntos).
3. Se acepta: contorno de 4 puntos (los 4 primeros del hexágono) y un «eje» con los otros 2. La extrusión pasa de 16 000 a otra pieza sin error.

Con un contorno interior, un octógono se convierte en dos cuadriláteros. El contexto del chat tampoco indica qué puntos son de cada contorno.

**F3 · Media. El barrido ignora en silencio los contornos adicionales.**
1. Perfil libre con dos cuadrados separados.
2. «Barrido circular». Recorre solo el principal, sin aviso. La transición (loft) sí rechaza este perfil.

### Observaciones (no bloquean)

- El asistente no puede elegir región: `extrude` o `revolve` de un perfil con varias queda detenido.
- A 128 vértices no se puede pasar un contorno cerrado a auxiliar (necesita un punto más).
- El menú de transición ofrece perfiles con varios contornos que luego rechaza.
- El mensaje de autointersección de un segundo contorno no dice cuál es.
- El inspector reclasifica las regiones en cada redibujado, en el hilo principal (hasta 16 ms).
- Quitar y volver a crear el contorno principal, o convertirlo ida y vuelta, depende del mismo identificador constante (F1).
- `README.md` (fila 14.2) sigue dando por pendientes los contornos interiores arbitrarios.

### Omitido

Interfaz a mano (ratón, teclado, VoiceOver) y STEP en aplicación externa: pantalla bloqueada. El editor se revisó solo en código. Asistente con modelo real: usa la cuenta del usuario.

## Segunda validación · commit `1b1eac0`

**Resultado: aprobada**, con pruebas obligatorias pendientes: `checkMetalSheet` (bloqueada) e interfaz a mano (omitida). Según la sección 13, la entrega no puede declararse cerrada hasta ejecutarlas.

Pantalla bloqueada de nuevo.

| Comando | Resultado |
|---|---|
| `cmake` + `ctest`, `swift build` del MCP | Aprobado |
| `OTRIFORM_TEST_CODEX=1 scripts/build-app.sh --test` | Falla solo en `checkMetalSheet` |
| Igual, sin esa llamada | Aprobado completo, con las regresiones de QA y el cliente Codex |
| `codesign` (app y zip) | Aprobado |
| `tests/async_frames.py` (app, helper, pruebas) | 0 fuera de marco |

| Fallo | Estado | Comprobación |
|---|---|---|
| F1 Rigidez y Punto fijo frente a Cuerda y Dirección | Corregido | Regresión y sonda: se rechaza |
| F2 Hueco fijo | Corregido (ver observación 2) | El ajuste conserva centro y radio; el editor lanza el error (revisado en código, no en pantalla) |
| F3 Eliminar punto | Corregido | `removeVertex` y `appendVertex` con regresión |
| F4 Grados de libertad | Corregido | Cuerpos rígidos de 8 a 128 lados, radios 0,05 a 9000, con cuerdas, tiras mínimas, duplicadas y 512 restricciones: 3 y 1 |
| F5 Recortar | Corregido | Regresión y sonda; extender revisado en código |
| F6 Simetría degenerada | Corregido | El panel ya no la ofrece |

Las expectativas de QA no se relajaron: el cambio en `tests/` solo añade comprobaciones.

### Observaciones nuevas (no bloquean)

1. **Rigidez rechaza cambios que sí tienen solución.** Rectángulo con Rigidez en P2→P3; cambiar Cuerda de P1→P2 a 55 se rechaza, aunque bastaría trasladar P2→P3. La regla antigua «Rígido» lo hace. Se conserva el estado válido.
2. **Hueco fijo, caso límite.** Dos huecos de igual radio y V, A con Punto fijo: escribir en el Centro U de A el de B se acepta y borra la restricción. La geometría superpuesta se rechaza al aplicar, pero A ya queda libre para moverlo otra vez.
3. **Perfiles casi rectos.** Tira triangulada de 1000 mm: correcta con flecha relativa ≥ 1e-4 (128 lados) y ≥ 1e-5 (8 y 32). Con 1e-6 marca redundancias y grados de más; el algoritmo anterior acertaba más en ese extremo. Con 128 y 1e-5, fijar un punto da 2 en vez de 1. El error es hacia «quedan grados», no hacia el candado verde.
4. Recortar la esquina P2 borra sin aviso una distancia diagonal P2-P4 (el punto deja de existir).
5. Siguen las observaciones de MCP, catálogo, mensajes de segmento nulo y bloqueo con 512 restricciones. El tablero de `README-FASE-28.md` sigue sin actualizar.

## Primera validación · commit `24c2363`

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
