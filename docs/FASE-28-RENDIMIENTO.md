# Fase 28 · Rendimiento

## 28-E1 (commit `24c2363`)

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
