# Fase 28 · Rendimiento

## 28.27 · `8f95208`

Apple M5, `-O`, mediana de 3 con `OTRIFORM_BENCH=boceto OTRIFORM_BENCH_ROUNDS=3 workspace-check [grupo]`. Carga del equipo entre 3 y 4,8.

| Caso | Arrastre | Diagnóstico | Diagnóstico incompatible |
|---|---|---|---|
| 32 vértices, 31 distancias | 0,15 ms | 0,13 ms | 1,1 ms |
| 64, 63 | 0,45 ms | 0,77 ms | 3,8 ms |
| 128, 127 | 1,7 ms | 5,7 ms | 8,7 ms |
| 128, 384 | 5,6 ms | 47 ms | **154 ms** |
| 128, 512 y 32 huecos | 8,4 ms | 90 ms | **322 ms** |

| Caso | Desde cero | Editar y actualizar |
|---|---|---|
| 32 huecos, 128 vértices | 136 ms | 146 ms |
| 32 contornos, 128 vértices | 240 ms | 238 ms |
| Spline de 64 / 128 puntos, extruir | 0,59 / 0,75 s | 0,59 / 0,73 s |
| Trayectoria de 8 / 32 / 128 rectas | 0,07 / 0,34 / 1,4 s | igual |
| Trayectoria con spline de 8 / 32 / 128 puntos | 0,20 / 1,1 / **6,9 s** | 0,20 / 1,1 / **7,1 s** |

- **Objetivos.** El arrastre (33 ms) se cumple siempre, sin contar el dibujo. El diagnóstico (100 ms) se cumple en los casos habituales y falla en los incompatibles con 384 restricciones o más.
- **Hilo principal.** Resolver algo incompatible en el límite lo bloquea 0,32 s. El barrido corre fuera de él.
- **Contexto del asistente.** Repite el diagnóstico de cada boceto en el hilo principal en cada mensaje: 6 ms con 128 vértices y 90 ms en el límite. No justifica una caché.
- **Sin medir:** memoria, fluidez del visor y del editor, e historial largo, que no se repitió desde la 27-E2.

## 28-E4, cuarta validación · `cb2c02c`

La comprobación al exportar STEP añade poco: 0,02 a 0,15 s en extrusiones y revoluciones de 18 a 126 puntos (antes 0,01 s o menos), y 0,04 a 0,56 s en los documentos de 32 y 64 puntos, sin contar la regeneración. Corre fuera del hilo principal.

## 28-E4, tercera validación (`6664d81`)

Extrusión de spline cerrada de 64 puntos con chaflán: 0,8 s. La misma revolucionada 90° con chaflán: 25 s de proceso completo y 1,8 millones de vértices (32 puntos: 2,4 s). Marcos asíncronos: 0 fuera.

## 28-E4, segunda validación (`d882804`)

Umbrales de la 28.20 cumplidos sin cambiarlos (lista de regiones < 0,2 s y extrusión < 1 s con 64 puntos). Revolución cerrada de 64 puntos: 5,7 s de proceso completo y 1 068 840 vértices de malla; límite documentado. Un STEP con splines reimportado vuelve a mallarse con el mallador lento: hasta 26 s (QA F5). Marcos asíncronos: 0 fuera (app 122, helper 1012, pruebas 305).

## 28-E4 (`e68933e`)

Apple M5, macOS 27.2, `-O`, una medición por fila.

### Spline cerrada (radio 100 ± 3 mm, un vértice)

| Puntos | Regiones | Extruir | Revolución 360° | Resolver G2 de costura | Arrastre con G2 |
|---|---|---|---|---|---|
| 16 | 5 ms | 28 ms | 2,2 s | 12 ms | 6 ms |
| 64 | 0,84 s | 2,9 s | 93 s | 0,18 s | 91 ms |
| 128 | motor lo rechaza (QA F2) | — | — | 0,91 s | 0,45 s |

Referencia sin splines: revolución de 64 arcos, 1,0 s. En la revolución el motor construye el sólido en 0,8 s; el resto es mallado.

### Rectángulo 300 × 100 con un lado spline en zigzag

| Puntos | `regionChoices` (hilo principal) | Extruir |
|---|---|---|
| 32 | 58 ms | 0,20 s |
| 64 | 0,58 s | 2,1 s |
| 126 | 5,4 s | 23 s |

Marcos asíncronos: 0 fuera (app 122, helper 1012, pruebas 305). No medido: memoria, apertura, giro del visor y fluidez del editor.

## 28-E3 corregida (`6106277`)

Marcos asíncronos: 0 fuera (app, helper y pruebas). Tiempos de proyección no repetidos.

## 28-E3 (commit `686c75a`)

Apple M5, macOS 27.2.1, `-O`. Placa de polígono regular; contorno de cara proyectado y cotas a puntos libres. Una medición por fila.

| Puntos del boceto / cotas | Proyectar | Regenerar sin cambios | Regenerar tras cambiar el origen | Diagnóstico |
|---|---|---|---|---|
| 37 / 16 | 7 ms | 4 ms | 6 ms | 0,1 ms |
| 69 / 32 | 14 ms | 8 ms | 12 ms | 0,3 ms |
| 120 / 55 | 26 ms | 16 ms | 26 ms | 1,2 ms |

Marcos asíncronos: 0 fuera (app 122, helper 1012, pruebas 304). No medido: memoria, apertura, giro del visor, fluidez del editor y boceto con 512 restricciones.

## 28-E2 corregida (`684f208`)

Sin cambios apreciables: clasificar 128 vértices y 32 círculos, 16 ms; extruir esa región, 68 ms. Marcos asíncronos: 0 fuera (app 122, helper 1012, pruebas 302).

## 28-E2 (commit `fadd915`)

Apple M5, macOS 27.2.1, `-O`, pantalla bloqueada. Comparación con `main` `d98080e`: extrusión de un polígono regular con 32 huecos, mediana de 11.

| Vértices | `d98080e` | `fadd915` |
|---|---|---|
| 32 | 67 ms | 71 ms |
| 64 | 84 ms | 91 ms |
| 128 | 117 ms | 132 ms (+13 %) |

Varios contornos: clasificar regiones tarda 3,5 ms (1 × 128 o 2 × 64 vértices), 6 ms (32 cuadrados) y 16 ms (128 vértices y 32 círculos); extruir esta última región, 68 ms. Marcos asíncronos: 0 fuera (app 122, helper 1012, pruebas 301). No medido: memoria, apertura, giro del visor y fluidez del editor.

## 28-E1 corregida (commit `1b1eac0`)

Mismo equipo. El cálculo de rango pasa a Gram-Schmidt con pivote: corrige los grados y encarece el diagnóstico.

| Caso (diagnóstico) | Base `f0e6160` | `24c2363` | `1b1eac0` |
|---|---|---|---|
| 32 vértices, longitudes fijas | 0,013 ms | 0,023 ms | 0,097 ms |
| 64 | 0,042 ms | 0,089 ms | 0,64 ms |
| 128 | 0,150 ms | 0,229 ms | 5,1 ms |
| 128 vértices, 384 a 512 distancias | | 2 a 9 ms (grados mal) | 21 a 77 ms |
| 128 vértices, 32 huecos, 512 restricciones | | 7,4 ms (grados mal) | 137 ms |

La regresión supera de sobra el 20 %. El caso habitual queda muy por debajo de 100 ms; el límite de 512 lo supera (fuera del hilo principal). Arrastre sin cambios (128: 1,06 ms). En el límite, cambiar una cota o resolver algo incompatible sigue en unos 217 ms en el hilo principal.

Suite: 32 / 64 / 128 vértices diagnostican en 0,12 / 0,74 / 5,3 ms. Marcos asíncronos: 0 fuera (app 122 medidas, helper 1012, pruebas 300).

## 28-E1 primera entrega (commit `24c2363`)

Equipo: Apple M5, 16 GB, macOS 27.2.1, Swift 6.4, compilación `-O`. Pantalla bloqueada durante las mediciones.

### Perfil de 128 vértices (suite, con restricciones de distancia)

| Vértices | Diagnóstico | Resolución | Arrastre | Rechazo |
|---|---|---|---|---|
| 32 | 0,05 ms | 0,11 ms | 0,13 ms | 0,8 ms |
| 64 | 0,16 ms | 0,30 ms | 0,37 ms | 3,0 ms |
| 128 | 0,48 ms | 1,2 ms | 1,7 ms | 17 ms |

### Comparación con la base `f0e6160` (longitudes fijas, mediana de 21)

| Vértices | Diagnóstico base → E1 | Arrastre base → E1 |
|---|---|---|
| 32 | 0,013 → 0,022 ms | 0,156 → 0,082 ms |
| 64 | 0,043 → 0,089 ms | 0,736 → 0,236 ms |
| 128 | 0,152 → 0,230 ms | 2,38 → 1,03 ms |

El diagnóstico tarda entre un 50 % y un 110 % más (supera el umbral del 20 %). Son décimas de milisegundo, muy por debajo del objetivo de 100 ms. El arrastre mejora.

### Límite: 128 vértices, 32 huecos y 512 restricciones

| Operación | Tiempo | Resultado |
|---|---|---|
| Comprobar referencias | 0,1 ms | |
| Diagnóstico compatible | 7,5 ms | Grados incorrectos, ver QA F4 |
| Cambiar una cota un 2 % | 215 ms | «No convergió»; corre en el hilo principal |
| Diagnóstico incompatible | 218 ms | Supera los 100 ms |
| Resolución incompatible | 219 ms | Corre en el hilo principal al editar un campo |

Las ediciones que no son de arrastre (`PolygonEditor.change`) resuelven en el hilo principal: hasta unos 220 ms de bloqueo en el límite.

### Marcos asíncronos (`tests/async_frames.py`)

| Ejecutable | Funciones medidas | Fuera de marco |
|---|---|---|
| `Otriform` | 122 de 137 | 0 |
| `OtriformMCP` | 1012 de 1036 | 0 |
| Pruebas | 300 de 323 | 0 |

### No medido

Memoria, apertura y giro del visor con el reductor, y fluidez visual del arrastre (pantalla bloqueada).

### Corrección de la 28.20 (splines)

Mismas formas y misma aplicación, con el motor de `d1c304d` y el corregido.

| Caso | Lista de regiones | Regenerar |
|---|---|---|
| Ondulada 64, extruir | 576 → 4 ms | 2,03 → 0,20 s |
| Ondulada 126, extruir | 5,28 s → 7 ms | 22,9 → 1,06 s |
| Ondulada 128, extruir | rechazada → 7 ms | rechazada → 1,13 s |
| Cerrada 64, extruir | 789 → 5 ms | 2,77 → 0,28 s |
| Cerrada 64, revolución 360° | 785 → 3 ms | 84,9 → 5,4 s |

Causas: comparación de todos los trozos de la curva sin descarte por cajas y mallado de OpenCASCADE cuadrático en los contornos largos. Los cuerpos con splines se mallan ahora con Delabella; los demás y toda exportación STL, como antes. Error relativo de volumen medido con 64 y 126 puntos: ≤ 1,2e-6.

La revolución cerrada de 64 puntos sigue en 5,4 s (fuera del hilo principal): son cerca de 1 millón de vértices de malla. Con 32 puntos el mallado tarda 0,5 s y con 48, 2,4 s. Límite propuesto si se exige 1 s: 32 puntos en revoluciones completas.
