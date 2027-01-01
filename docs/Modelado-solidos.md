# Modelado de sólidos

Guía de las operaciones de la fase 29. Hoy están las dos primeras entregas.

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

Los documentos guardados con estos detalles necesitan la versión 17 o posterior.

## Desmoldeo

Inclina las paredes de una pieza respecto a una cara que conserva su tamaño, para que salga del molde.

1. Elige la cara plana que no debe cambiar, normalmente la base.
2. **Detalles → Desmoldeo (cara neutra)…** Las caras que la tocan quedan como paredes.
3. Haz clic en una cara para añadirla o quitarla de las paredes. También puedes usar el menú **Paredes**.
4. Escribe el ángulo y elige **Hacia dentro** (quita material al alejarse de la cara neutra) o **Hacia fuera**.
5. La flecha **Extracción** marca hacia dónde sale el molde. Previsualiza y aplica.

- Las paredes pueden ser planas, cilíndricas o cónicas, y no pueden ser paralelas a la cara neutra.
- Open CASCADE inclina también las caras tangentes a una pared elegida.
- El ángulo va de 0° a 90°, sin incluirlos, y admite variables y configuraciones. Si las paredes no se pueden cerrar, no se aplica.
- Después de previsualizar, los clics no cambian las paredes: cambia el ángulo o cancela.
- Si una pared deja de existir, el paso se detiene: pulsa **Quitar paredes** y elígelas de nuevo.

El tipo del asistente y de MCP es `draft_faces`, con `neutralFaceNumber`, `faceNumbers`, `angleDegrees` e `inward`.

Los documentos guardados con el desmoldeo usan la versión 18.
