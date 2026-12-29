# Otriform · Qué funciona, qué falta y qué sigue

Resumen al 28 de diciembre de 2026. El detalle de uso está en [README.md](README.md), y el tablero con encargos y criterios de aceptación, en [README-INTEGRACION.md](README-INTEGRACION.md).

- **Publicado en `main`:** todo lo de «Ya funciona».
- **Terminado, sin publicar:** la entrega 27-E2, que acelera la edición.
- **Siguiente:** publicar la 27-E2 y empezar la 27-E3.

## Ya funciona

| Área | Qué puedes hacer |
|---|---|
| Bocetos | Rectángulos, círculos, elipses, perfiles libres con arcos y huecos, reglas entre segmentos y longitudes fijas |
| Sólidos | Extruir, revolucionar, barrer, hacer transiciones, cortar, perforar, redondear, achaflanar y vaciar |
| Varios cuerpos | Mover, copiar, reflejar, unir, restar e intersecar. Patrones de agujeros |
| Mecánica | Engranajes rectos, rodamientos, tornillería, articulaciones y simulación de transmisiones |
| Chapa | Uno o dos pliegues, desarrollo y contorno de corte en DXF |
| Componentes | Árbol con carpetas, copias enlazadas, ocultar, aislar, vista en corte y vista explosionada |
| Historial | Editar pasos anteriores, deshacer y rehacer |
| Referencias (27-E1) | Un redondeo o un boceto sigue en su arista o cara al cambiar medidas. Si la pierde, el paso se detiene, avisa y se puede reparar |
| Planos | Tres vistas, una sección, cotas exteriores, PDF y DXF |
| Archivos | Documento `.otriform`, importar un STEP de un sólido y exportar STEP y STL |
| Análisis | Masa, centro de masa, tracción simple y barras 1D |
| Asistente | Chat con ChatGPT, Claude o Apple Intelligence. Propone cambios y tú los apruebas |
| MCP | Codex y Claude Code pueden diseñar en el documento que autorices |

## Terminado, sin publicar: 27-E2

Al editar solo se recalculan los pasos afectados.

| Pieza | Editar el último paso, antes | Con la 27-E2 |
|---|---|---|
| 100 pasos encadenados | 1,62 s | 0,14 s |
| Transmisión de ejemplo | 0,61 s | 0,07 s |
| Dron de prueba, 44 pasos | 0,51 s | 0,004 s |

QA aprobó el cálculo en `ab18e79`. **Falta** validar el conjunto con las nuevas pruebas de QA, pasar las pruebas completas, que necesitan unos 6 minutos con la pantalla desbloqueada, y publicarla. Editar el primer paso de una cadena larga seguirá tardando casi lo mismo que abrirla.

## Qué falta

### Fase 27 · Motor paramétrico

| Entrega | Qué añade | Estado |
|---|---|---|
| 27-E1 | Referencias que no se pierden, y reparación | ✅ Publicada |
| 27-E2 | Edición más rápida | 🟣 En validación final |
| 27-E3 | Suprimir y reordenar pasos. Variables y ecuaciones, como `largo = ancho / 1,5` | ⬜ Sin empezar |
| 27-E4 | Varias configuraciones de una pieza, asistente y MCP al día, y validación de la fase | ⬜ Sin empezar |

### Fases 28 a 35

Ninguna ha empezado.

| Fase | Qué añade |
|---|---|
| 28 · Croquizador | Cotas y reglas que se resuelven a la vez, varios contornos, aristas proyectadas, splines y bocetos 3D |
| 29 · Sólidos | Redondeo variable, desmoldeo, nervaduras y patrones de cualquier operación |
| 30 · Ensamblajes | Piezas en archivos enlazados, restricciones de montaje y colisiones con 50 a 100 componentes |
| 31 · Planos | Hojas guardadas, cotas que siguen a la pieza, tolerancias, cajetín y lista de materiales |
| 32 · Intercambio | STEP con varios sólidos, nombres, colores y jerarquía. Importar DXF e IGES |
| 33 · Superficies | Crear, recortar y unir superficies hasta obtener un sólido |
| 34 · Simulación | Tensiones y deformaciones 3D |
| 35 · Fabricación | Chapa con más pliegues, soldadura, moldes y trayectorias de mecanizado |

### Correcciones pequeñas

- [x] La prueba de Metal se ejecuta detrás del escritorio y distingue una hoja vacía de una superficie dibujada.
- [ ] Al vaciar algunas piezas salen mensajes poco claros: «Cara sin teselar» y «gp_Dir()…».

### Comprobaciones a mano

Las pruebas automáticas no cubren esto:

- [ ] Recorrer con ratón y trackpad los menús, la vista previa y la reparación de pasos detenidos.
- [ ] Usar la app con VoiceOver.
- [ ] Abrir un STEP, un DXF y un PDF exportados en otro programa.
- [ ] Imprimir una pieza de prueba y medirla.
- [ ] Abrir el ZIP en otro Mac con Apple Silicon y sin herramientas de desarrollo.

## Qué podemos ir implementando

Orden propuesto, según lo que cada parte necesita y cuánto cambia el uso diario:

1. **Publicar la 27-E2.** Ya está hecha, y los ensamblajes dependen de ella.
2. **27-E3: variables, suprimir y reordenar.** Cambias una medida y toda la pieza se ajusta.
3. **27-E4: configuraciones y asistente.** Cierra la fase 27.
4. **28.1: reglas que se resuelven a la vez.** Es la base del resto del croquizador.
5. **29.1 a 29.4: desmoldeo, nervaduras y patrones.** Útiles sobre todo para piezas impresas o de plástico.
6. **30: ensamblajes.** De ella dependen la lista de materiales, el STEP con jerarquía y las estructuras soldadas.

**Pueden adelantarse** porque solo necesitan lo ya publicado:

- 31.1 a 31.3: hojas guardadas, cotas que siguen a la pieza y tolerancias.
- 32.1 y 32.3: STEP con varios sólidos, nombres y colores, e importación de DXF.
- 35.1: chapa con más pliegues.

**Requiere una decisión antes de empezar:** la fase 34 necesita elegir el mallador y el programa de cálculo, y revisar sus licencias.
