# Otriform · Qué funciona, qué falta y qué sigue

Resumen al 1 de enero de 2027. El detalle de uso está en [README.md](README.md), y el tablero con encargos y criterios de aceptación, en [README-INTEGRACION.md](README-INTEGRACION.md).

- **En `main`:** todo lo de «Ya funciona». Las fases 27 y 28 pasan las pruebas automáticas.
- **Siguiente:** cerrar las fases 27 y 28.

## Ya funciona

| Área | Qué puedes hacer |
|---|---|
| Bocetos | Rectángulos, círculos, elipses, perfiles libres con arcos, splines y huecos, varios contornos, 15 restricciones, proyecciones y trayectorias 3D |
| Sólidos | Extruir, revolucionar, barrer, hacer transiciones, cortar, perforar, redondear, achaflanar y vaciar |
| Varios cuerpos | Mover, copiar, reflejar, unir, restar e intersecar. Patrones de agujeros |
| Mecánica | Engranajes rectos, rodamientos, tornillería, articulaciones y simulación de transmisiones |
| Chapa | Uno o dos pliegues, desarrollo y contorno de corte en DXF |
| Componentes | Árbol con carpetas, copias enlazadas, ocultar, aislar, vista en corte y vista explosionada |
| Historial | Editar, suprimir y reordenar pasos, deshacer y rehacer. Variables, fórmulas y configuraciones |
| Referencias (27-E1) | Un redondeo o un boceto sigue en su arista o cara al cambiar medidas. Si la pierde, el paso se detiene, avisa y se puede reparar |
| Planos | Tres vistas, una sección, cotas exteriores, PDF y DXF |
| Archivos | Documento `.otriform`, importar un STEP de un sólido y exportar STEP y STL |
| Análisis | Masa, centro de masa, tracción simple y barras 1D |
| Asistente | Chat con ChatGPT, Claude o Apple Intelligence. Propone cambios y tú los apruebas |
| MCP | Codex y Claude Code pueden diseñar en el documento que autorices |

## Edición más rápida desde la 27-E2

Al editar solo se recalculan los pasos afectados.

| Pieza | Editar el último paso, antes | Con la 27-E2 |
|---|---|---|
| 100 pasos encadenados | 1,62 s | 0,14 s |
| Transmisión de ejemplo | 0,61 s | 0,07 s |
| Dron de prueba, 44 pasos | 0,51 s | 0,004 s |

Editar el primer paso de una cadena larga sigue tardando casi lo mismo que abrirla.

## Qué falta

### Fase 27 · Motor paramétrico

| Entrega | Qué añade | Estado |
|---|---|---|
| 27-E1 | Referencias que no se pierden, y reparación | ✅ Aprobada |
| 27-E2 | Edición más rápida | ✅ Aprobada |
| 27-E3 | Suprimir y reordenar pasos. Variables y ecuaciones, como `largo = ancho / 1,5` | 🟣 Aprobada, faltan pruebas a mano |
| 27-E4 | Varias configuraciones de una pieza, asistente y MCP al día | 🟣 Aprobada, faltan pruebas a mano |

### Fase 28 · Croquizador

| Entrega | Qué añade | Estado |
|---|---|---|
| 28-E1 | 15 restricciones que se resuelven a la vez | 🟣 Aprobada, faltan pruebas a mano |
| 28-E2 | Geometría de construcción, varios contornos y regiones | 🟣 Aprobada, faltan pruebas a mano |
| 28-E3 | Aristas y caras proyectadas que siguen a su original | 🟣 Aprobada, faltan pruebas a mano |
| 28-E4 | Splines con continuidad | 🟣 Aprobada, faltan pruebas a mano |
| 28-E5 | Trayectorias y barrido circular 3D | 🟣 Aprobada, faltan pruebas a mano |
| 28-E6 | Asistente, rendimiento y validación de la fase | 🟣 Aprobada, faltan pruebas a mano |

### Fases 29 a 35

La 29 tiene cinco entregas en pruebas, [redondeo variable, chaflán de dos distancias, desmoldeo, nervaduras, patrones de operaciones, barrido libre y transición guiada](docs/Modelado-solidos.md) ([plan](README-FASE-29.md)). Lo demás no tiene código.

Prueba a mano de la 29-E1: elige una arista, crea cada detalle desde **Detalles**, comprueba las marcas, intercambia, aplica, deshaz, y repite con teclado y VoiceOver.

Prueba a mano de la 29-E2: elige la base de una caja, **Detalles → Desmoldeo**, quita y añade una pared con clics, comprueba la flecha, cambia el sentido, aplica y deshaz.

Prueba a mano de la 29-E3: dibuja una trayectoria abierta, elige la cara superior de una placa, **Detalles → Nervadura**, comprueba el origen y los ejes, cambia lado y altura, aplica y deshaz. Repite con una caja abierta y **Primer contacto**.

Prueba a mano de la 29-E4: taladra una placa, **Detalles → Repetir operación (patrón)**, prueba los cuatro tipos, cambia el número, aplica y deshaz, y repite con teclado y VoiceOver.

Prueba a mano de la 29-E5: dibuja una sección y una trayectoria perpendicular a ella, **Crear → Barrido libre**. Después dos cuadrados, **Transición guiada**, añade un tercero, reordena, cambia el punto inicial y activa guías.

| Fase | Qué añade |
|---|---|
| 29 · Sólidos | Redondeo variable, desmoldeo, nervaduras y patrones de cualquier operación |
| 30 · Ensamblajes | Piezas en archivos enlazados, restricciones de montaje y colisiones con 50 a 100 componentes |
| 31 · Planos | Hojas guardadas, cotas que siguen a la pieza, tolerancias, cajetín y lista de materiales |
| 32 · Intercambio | STEP con nombres, colores y jerarquía. Importar DXF e IGES |
| 33 · Superficies | Crear, recortar y unir superficies hasta obtener un sólido |
| 34 · Simulación | Tensiones y deformaciones 3D |
| 35 · Fabricación | Chapa con más pliegues, soldadura, moldes y trayectorias de mecanizado |

### Correcciones pequeñas

- [x] La prueba de Metal se ejecuta detrás del escritorio y distingue una hoja vacía de una superficie dibujada.
- [ ] Al vaciar algunas piezas salen mensajes poco claros: «Cara sin teselar» y «gp_Dir()…».

### Pruebas a mano

Son lo único que falta para cerrar las fases 27 y 28. Trabaja sobre copias de tus documentos.

**Unos 20 minutos, con ratón**

- [ ] **Historial.** Abre la transmisión de ejemplo. Edita un paso anterior, suprime otro, muévelo, deshaz y rehaz.
- [ ] **Reparación.** En una placa con un agujero y una esquina redondeada, lleva el agujero a esa esquina. El redondeo debe detenerse y dejarte elegir otra arista.
- [ ] **Variables.** Define `ancho = 60`, vincúlalo a la placa y cámbialo a 90. Crea dos configuraciones y alterna entre ellas.
- [ ] **Boceto.** Dibuja un rectángulo, añade reglas y cotas hasta que salga el candado verde y arrastra un punto.
- [ ] **Proyección y spline.** Proyecta una arista, cambia la pieza de origen y comprueba que la sigue. Convierte un lado en spline.
- [ ] **Trayectoria 3D.** Añade puntos en dos planos, gira la vista, mueve un punto por un eje, curva un lado y haz el barrido.
- [ ] **Guardar.** Guarda, cierra la app, reabre y compara las medidas.

**Con otros medios**

- [ ] Repite el boceto y la trayectoria solo con teclado y con VoiceOver.
- [ ] Abre un STEP, un DXF y un PDF exportados en otro programa. Anota cuál y su versión.
- [ ] Pide una pieza al asistente con tu cuenta y aprueba la propuesta.
- [ ] Imprime una pieza de prueba y mídela.
- [ ] Abre el ZIP en otro Mac con Apple Silicon y sin herramientas de desarrollo.

## Qué sigue

1. **Cerrar las fases 27 y 28** con las [pruebas a mano](#pruebas-a-mano).
2. **29-E1 y E2:** detalles variables y desmoldeo.
3. **30.1 y 30.2:** piezas enlazadas y restricciones de montaje. Empieza con un prototipo de dos documentos.
4. **31.1 a 31.3 y 32.1:** hojas guardadas con cotas asociativas, y STEP con nombres y colores.
5. El resto de la 29 y la 30. Después, 32.2 y 31.4.

**Sin calendario:** 33, 34 y 35. La 34 necesita elegir mallador y programa de cálculo, y revisar sus licencias. La 35.5 necesita una máquina concreta.
