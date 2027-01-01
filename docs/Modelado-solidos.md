# Modelado de sólidos

Guía de las operaciones de la fase 29. Hoy está la primera entrega.

## Redondeo variable

El radio pasa de un valor a otro a lo largo de una arista, de forma proporcional a la longitud.

1. Elige una arista con ⌥ + clic.
2. **Detalles → Redondeo variable…**
3. Escribe el radio inicial y el final. La vista marca **Inicio** y **Fin**.
4. **Intercambiar inicio y fin** cambia en qué extremo queda cada radio.
5. Previsualiza y aplica. Un solo deshacer lo quita.

## Chaflán de dos distancias

Cada una de las dos caras de la arista pierde una distancia distinta.

1. Elige una arista con ⌥ + clic.
2. **Detalles → Chaflán de dos distancias…**
3. Escribe la distancia A y la B. La vista marca las caras **A** y **B**.
4. **Intercambiar caras A y B** cambia en qué cara se mide cada una.

## Qué aristas sirven

- Una sola arista recta o en arco, con dos extremos.
- No sirven las costuras, las circunferencias completas ni las aristas que continúan tangentes en otras.
- Las medidas van de 0,001 a 10 000 mm y deben caber en las caras vecinas.

## Al cambiar la pieza

- Cada medida sigue en su extremo o cara al cambiar dimensiones, girar, reflejar o copiar.
- Las dos medidas admiten variables, fórmulas y configuraciones.
- Si una medida deja de caber al abrir un documento, el paso queda detenido. En la ventana, una edición que lo dejaría así se rechaza y la pieza no cambia.
- Si no se puede saber cuál era el extremo, elige de nuevo la arista y comprueba el inicio.

## Asistente y MCP

Los tipos son `variable_fillet` y `asymmetric_chamfer`. El primero recibe en `startMm` las coordenadas del extremo inicial; el estado del documento da los extremos de cada arista en `edgeEnds`. El segundo recibe en `faceNumber` la cara de `distanceMm`.

Los documentos guardados con esta versión usan la 17 y no abren en compilaciones anteriores.
