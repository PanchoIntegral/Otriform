# Fase 29 · Aceptación y regresiones

## 29-E1 · `49bb0cf`

**Resultado: aprobada en lo automatizado. No es un dictamen independiente:** la misma sesión implementó y validó. Falta probar la ventana a mano.

Base `ef31793`. Swift 6.4, Open CASCADE 8.0.2, macOS en Apple silicon.

### Verificado

| Comprobación | Resultado |
|---|---|
| Suite de la base, antes de cambiar nada | 52 de 52 y motor 2/2 |
| Motor, con `engine/tests/details.cpp` | 2/2 |
| Compilación de la app, helper y firma | Aprobado |
| Las 53 comprobaciones de la app, con MCP y Codex simulado, en cinco procesos a la vez | Aprobado |
| `tests/async_frames.py` | 0 fuera de marco (app 128, helper 1012, pruebas 319) |

No se ejecutó la suite en un solo proceso con `scripts/build-app.sh --test`.

### Medidas

Caja de 60 × 40 × 10 mm, arista superior de 60 mm.

| Caso | Esperado | Resultado |
|---|---|---|
| Redondeo 2 → 5, volumen | 23 832,61 ± 0,05 mm³ | 23 832,61 |
| Radio en 0, 7, 15, 30, 45 y 60 mm, en los dos sentidos | 2 + x/20 ± 0,01 mm | Dentro |
| Chaflán 2 × 4 y 4 × 2 | 23 760 mm³ y cada distancia en su cara | Aprobado |
| Medidas iguales | Lo mismo que las herramientas de antes | Aprobado |
| Largo 80 y 40 | 31 776,81 / 15 888,41 y 31 680 / 15 840 mm³ | Aprobado |
| Alto 4 con radio final 5, y volver a 10 | El paso se detiene y se recupera | Aprobado |

También: girar, reflejar, copias enlazadas, perder el extremo inicial y repararlo, fórmulas, configuraciones, documentos incompletos, deshacer, guardar, reabrir, STEP y propuestas del asistente.

### Cambios respecto al contrato

| | Qué pasó | Decisión |
|---|---|---|
| D1 | Con dos radios, Open CASCADE suaviza los extremos: a un cuarto medía 2,59 mm y no 2,75 | Se da la ley con 33 puntos sobre la recta. El error queda bajo 0,001 mm |
| D2 | Un radio de 11 mm en una cara de 10 daba un sólido que invadía la cara inferior | Se rechaza si cambia una cara que no toca la arista. También rechaza un detalle que corte un agujero vecino |
| D3 | Una medida imposible al editar un paso anterior | El paso se detiene en el documento. En la ventana la edición se rechaza, como con cualquier paso |

### Omitido

- Crear y editar los dos detalles a mano en la app: ratón, teclado y VoiceOver. El inspector se comprobó sin ventana visible.
- STEP en otro CAD.
- La comprobación de la hoja de Metal falló una vez con las cinco partes a la vez. Después pasó tres veces sola, igual que la base, y en la repetición completa.

## 29-E2 · Desmoldeo · `7a70a3a`

**Resultado: aprobada en lo automatizado. No es un dictamen independiente:** la misma sesión implementó y validó. Falta probar la ventana a mano.

### Verificado

| Comprobación | Resultado |
|---|---|
| Motor | 2/2 |
| Compilación de la app y del ayudante MCP, y firma | Aprobado |
| Las 54 comprobaciones de la app, con MCP y Codex simulado, en cinco procesos a la vez | Aprobado |
| `tests/async_frames.py` | 0 fuera de marco (app 128, ayudante 1012, pruebas 324) |

### Medidas

Caja de 60 × 40 × 10 mm, cuatro paredes a 3°.

| Caso | Esperado | Resultado |
|---|---|---|
| Hacia dentro, desde la base y desde la cara superior | 23 479,58 mm³ | Aprobado |
| Hacia fuera | 24 527,74 mm³ | Aprobado |
| Largo 80, fórmula a 6° y dos configuraciones | Volumen calculado | Aprobado |
| Ángulo 0°, 70°, 90° o no numérico; cara neutra, repetida, paralela o inexistente como pared | Rechazo | Aprobado |

También: agujero como pared, pared que deja de existir y su reparación, copias enlazadas, deshacer, guardar, reabrir, STEP, clic que añade y quita paredes, y propuestas del asistente y MCP.

### Decisiones

- El desmoldeo es un detalle más: hereda historial, fórmulas, copias y reparación de la cara neutra.
- Open CASCADE daba por bueno un agujero que, al estrecharse más allá del vértice de su cono, se plegaba sobre sí mismo. Se rechaza.
- La cara que falla se nombra en el mensaje; no se resalta en la vista.

### Omitido

- Probar a mano en la app: menú, clics en las caras, flecha, teclado y VoiceOver. El inspector se comprobó sin ventana visible.
- STEP en otro CAD.

## 29-E3 · Nervaduras · `2c2592a`

**Resultado: aprobada en lo automatizado. No es un dictamen independiente:** la misma sesión implementó y validó. Falta probar la ventana a mano.

### Verificado

| Comprobación | Resultado |
|---|---|
| Motor | 2/2 |
| Compilación de la app y del ayudante MCP, y firma | Aprobado |
| Las 55 comprobaciones de la app, con MCP y Codex simulado, en cinco procesos a la vez | Aprobado |
| `tests/async_frames.py` | 0 fuera de marco (app 128, ayudante 1012, pruebas 327) |

### Medidas

Base de 60 × 40 × 5 mm, refuerzo de 40 × 10 mm sobre la cara superior.

| Caso | Esperado | Resultado |
|---|---|---|
| Espesor 2 mm, a cada lado y centrado | 12 800 mm³ | Aprobado |
| Espesor 3 mm | 13 200 mm³ | Aprobado |
| Dos nervaduras que se cruzan | El cruce cuenta una vez | Aprobado |
| Bandeja abierta, desde el borde hasta el fondo, con dos profundidades | Volumen calculado | Aprobado |
| Sin tope, fuera de la pieza, solo por una arista, trazado cruzado o plegado, dentro del material | Rechazo | Aprobado |

También: cambiar el trazado, fórmulas y configuraciones, copias enlazadas, deshacer, guardar, reabrir, STEP, marcas del inspector y propuestas del asistente y MCP.

### Cambios respecto al contrato

| | Contrato | Lo hecho |
|---|---|---|
| D1 | Dos desfases del trazado y unión de extremos | La sección se barre a lo largo del trazado. El desfase de Open CASCADE fallaba con una sola recta y cerraba mal las esquinas |
| D2 | Guardar el tope y comprobar su referencia | El primer contacto se recalcula cada vez; no se guarda el tope. Si la pieza cambia, la pared lo sigue sin pedir reparación |
| D3 | Operación nueva | Es un detalle más, con el trazado como segunda entrada |

### Omitido

- Probar a mano en la app: menú, campos, marcas, teclado y VoiceOver.
- STEP en otro CAD.

## 29-E4 · Patrones de operaciones · `9f184ee`

**Resultado: aprobada en lo automatizado. No es un dictamen independiente:** la misma sesión implementó y validó. Falta probar la ventana a mano.

### Verificado

| Comprobación | Resultado |
|---|---|
| Motor | 2/2 |
| Compilación de la app y del ayudante MCP, y firma | Aprobado |
| Las 56 comprobaciones de la app, con MCP y Codex simulado | Aprobado. El grupo 5 (36) se repitió solo: en paralelo falló «La hoja de Metal se ve vacía», como en la E1 |
| `tests/async_frames.py` | 0 fuera de marco (app 128, ayudante 1012, pruebas 329) |

### Medidas

Placa de 100 × 60 × 10 mm.

| Caso | Esperado | Resultado |
|---|---|---|
| Cuatro taladros de 6 mm en línea | 60 000 − 360π mm³ | Aprobado |
| Cambiar el diámetro a 8 y el grosor a 20 | Las cuatro copias siguen | Aprobado |
| Seis en vuelta completa, simetría, cuatro sobre un contorno rectangular | Volumen y posición | Aprobado |
| 2, 32 y 128 instancias | Volumen | 0,01 s, 0,3 s y 2,6–3,0 s |
| Relieve, corte, nervaduras de altura fija y hasta el primer contacto | Volumen | Aprobado |
| Copia que se sale de la pieza | Se rechaza el patrón y se dice cuál | Aprobado |
| Reducir el número con un chaflán en una copia eliminada | Queda detenido, no salta a otra | Aprobado |

También: trayectoria espacial (motor), suprimir el original o la curva, copias posteriores que siguen al original, fórmulas, guardar, reabrir, STEP, deshacer, editor y propuestas del asistente y MCP.

### Cambios y límites respecto al contrato

| | Detalle |
|---|---|
| L1 | Un patrón y su original no se trasladan con «Cambiar también en las copias»: se rechaza con un mensaje |
| L2 | No se admiten como original las rejillas y coronas de agujeros, ni otro patrón |
| L3 | Como trayectoria plana valen trayectorias y perfiles de un contorno en un plano principal, no bocetos sobre una cara |
| L4 | La misma simetría aplicada dos veces no se comprueba por separado: la simetría crea una sola copia |

### Omitido

- Probar a mano en la app: menú, campos, teclado y VoiceOver.
- STEP en otro CAD.
- Espaciado sobre una spline no uniforme y patrón por trayectoria espacial desde la app.
- Rendimiento completo del contrato: mediana de cinco ejecuciones, memoria, latencia de la vista previa e historial de 512 pasos. Queda para 29.28.
- Dictamen de 28.25 sobre las trayectorias espaciales, que el contrato exige antes de aprobar patrones sobre ellas: sigue pendiente.

## 29-E5 · Barrido libre y transición guiada · `cadd0c7`

**Resultado: aprobada en lo automatizado. No es un dictamen independiente:** la misma sesión implementó y validó. Falta probar la ventana a mano y el dictamen de 28.25, que el contrato exige antes de aprobarla.

### Verificado

| Comprobación | Resultado |
|---|---|
| Motor | 2/2 |
| Compilación de la app y del ayudante MCP, y firma | Aprobado |
| Las 57 comprobaciones de la app, con MCP y Codex simulado, en cinco procesos a la vez | Aprobado |
| `tests/async_frames.py` | 0 fuera de marco (app 128, ayudante 1012, pruebas 331) |

### Medidas

| Caso | Esperado | Resultado |
|---|---|---|
| Rectángulo de 8 × 5 por una recta de 100 mm, en 3D y en plano | 4000 mm³ | Aprobado |
| El mismo por una spline espacial (motor) | Entre 40 × cuerda y 40 × polígono de control | Aprobado |
| Tres cuadrados de 10, 15 y 20 mm con guías por los vértices | 7000 mm³ | Aprobado, con cuatro guías y con una |
| Guía desplazada manteniendo los cruces | Cambia el volumen y la guía queda a ≤ 0,001 mm | Aprobado (motor) |
| Guía que no toca, guía que toca dos veces, trayectoria que se corta, sección no perpendicular | Rechazo | Aprobado |
| Círculos y sección dibujada sobre una cara | Volumen | Aprobado |

También: referencia de arista que se conserva y que se pierde al quitar una guía, guardar, reabrir, STEP, deshacer, los dos inspectores y propuestas del asistente y MCP.

### Cambios y límites respecto al contrato

| | Detalle |
|---|---|
| L1 | Con guías, cada sección se parte en las esquinas de todas, y las esquinas se unen con rectas. Así ninguna superficie queda doblada |
| L2 | Con una sola guía, cada contorno se parte además en cuartos |
| L3 | El centro de la sección barrida se coloca en el inicio de la trayectoria; no se puede anclar en otro punto |
| L4 | La trayectoria y las guías planas deben estar en un plano principal, no en una cara |
| L5 | Las marcas del visor numeran las secciones y su inicio; las dibujadas sobre una cara no se marcan |
| L6 | El barrido y la transición no tienen medidas vinculadas a fórmulas |

### Omitido

- Probar a mano: menús, inspector, marcas, teclado y VoiceOver.
- STEP en otro CAD.
- Reordenar secciones con referencias ya creadas (solo se comprobó quitando guías).
- Barrido por una spline espacial desde la app y comprobación de secciones normales a lo largo de ella.

## 29-E6 · Cierre · `a545cff`

**Resultado: la fase 29 sigue abierta.** Lo automatizado está aprobado; faltan pruebas obligatorias y el contrato no permite cerrar sin ellas. No es un dictamen independiente.

### Verificado

| Comprobación | Resultado |
|---|---|
| Motor | 2/2 |
| Las 58 comprobaciones de la app, con MCP y Codex simulado, en cinco procesos a la vez | Aprobado |
| Compilación de la app y del ayudante MCP, y firma | Aprobado |
| `tests/async_frames.py` | 0 fuera de marco (app 128, ayudante 1012, pruebas 332) |
| Documentos históricos de `tests/referencias` | Aprobado, dentro de la suite |
| Rendimiento | [FASE-29-RENDIMIENTO.md](FASE-29-RENDIMIENTO.md) |

### Caso de cierre

Una base de 100 × 60 × 20 mm con desmoldeo, nervadura, chaflán, redondeo, patrón de cuatro agujeros y chaflán en uno de ellos; un barrido libre y una transición como cuerpos aparte.

| Paso | Resultado |
|---|---|
| Ensanchar a 120 mm con otra configuración y volver | Aprobado, igual incremental y completo |
| Suprimir y reactivar el agujero original | Aprobado |
| Quitar una copia que usaba un chaflán, y reparar el chaflán en otra | Queda detenido y se repara |
| Reabrir y exportar los tres cuerpos a STEP | Mismos volúmenes |

### Abierto

| | Qué falta | Quién |
|---|---|---|
| P1 | Probar a mano cada entrega: menús, inspectores, clics, marcas, teclado y VoiceOver (pasos en `README-ESTADO.md`) | Usuario |
| P2 | Abrir un STEP en otro CAD y anotar cuál y su versión | Usuario |
| P3 | Dictamen de 28.25, y pruebas a mano de las fases 27 y 28 | Usuario y QA |
| P4 | QA independiente de las seis entregas | Quien el usuario elija |
| P5 | Los casos omitidos anotados en cada entrega, como el espaciado sobre una spline no uniforme | Pendiente |
