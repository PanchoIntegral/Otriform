# Modelado de sólidos

Guía de las operaciones de la fase 29. Hoy están las cinco primeras entregas.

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

## Nervaduras

Levanta una pared a lo largo de un trazado abierto y la une a la pieza.

1. Dibuja el trazado: una trayectoria abierta de rectas, arcos o splines. Sus puntos se leen desde el centro de la cara de apoyo.
2. Elige la cara plana de apoyo. **Detalles → Nervadura (cara de apoyo)…**
3. La vista marca el **Origen**, los ejes **U** y **V** y hacia dónde **Crece**.
4. Elige el trazado, el espesor y su **Lado** (izquierda o derecha según el sentido del trazado, o centrado).
5. Elige **Altura fija** o **Primer contacto**. **Invertir dirección** la hace crecer hacia dentro de la cara.

- **Primer contacto** recorta la pared contra la pieza. Toda la sección debe encontrar material; si parte pasa de largo, no se aplica.
- Para un refuerzo dentro de una caja abierta: dibuja de pared a pared, apoya en el borde, invierte la dirección y usa primer contacto.
- Dos nervaduras que se cruzan se crean una tras otra. El cruce no se cuenta dos veces.
- El origen es el centro de la cara. Si una edición anterior cambia el contorno de la cara, la nervadura se mueve con su centro.
- Se rechaza un trazado que se cruza, un espesor que pliega la pared y una pared que no queda unida o no añade material.

El tipo del asistente y de MCP es `rib`: `target`, `tool` (el trazado), `faceNumber`, `thicknessMm`, `side`, `reversed` y `heightMm` (0 es primer contacto). Los documentos con nervaduras usan la versión 19.

## Patrones de operaciones

Repite lo que hizo una perforación, un corte, un relieve o una nervadura, sin volver a dibujarlo.

1. Selecciona el cuerpo cuya **última** operación es la que quieres repetir.
2. **Detalles → Repetir operación (patrón)…**
3. Elige el tipo y sus datos, previsualiza y aplica.

| Tipo | Datos |
|---|---|
| Lineal | Dirección X, Y o Z y paso. Un paso negativo va en sentido contrario |
| Circular | Eje, centro y ángulo total. Con 360° no se repite la posición del original |
| Sobre curva | Trayectoria o perfil de un contorno. Reparte por longitud, con o sin giro, desde un extremo u otro |
| Simetría | Plano perpendicular a un eje. Crea una sola copia |

- El número de instancias incluye el original: de 2 a 128.
- Las posiciones sobre curva son relativas al inicio: la primera copia queda donde está el original y las demás se desplazan como avanza la curva.
- Si una copia se sale de la pieza o no la cambia, no se crea ninguna y el mensaje dice cuál.
- Cambiar el original cambia todas las copias. Al reducir el número, lo que usaba una cara o arista de una copia eliminada queda detenido.
- Una perforación en patrón de agujeros (las rejillas y coronas) no es un original admitido.

Los tipos del asistente y de MCP son `linear_feature_pattern`, `circular_feature_pattern`, `curve_feature_pattern` y `mirror_feature`. Los documentos con patrones de operaciones usan la versión 20.

## Barrido libre

Lleva un contorno cerrado cualquiera a lo largo de una trayectoria abierta. El barrido circular de antes sigue igual.

1. Dibuja la trayectoria (plana o 3D) y el boceto de la sección, en un plano **perpendicular al inicio** de la trayectoria.
2. Selecciona el boceto: **Crear → Barrido libre** y elige la trayectoria.
3. El centro de la sección se coloca en el inicio. La sección no puede tener huecos.

## Transición guiada

Une en orden dos o más bocetos cerrados, sin huecos, con guías opcionales.

1. Selecciona el primer boceto: **Crear → Transición guiada** y elige el segundo.
2. En el inspector añade, quita y reordena secciones; cada una tiene su **desfase**, su **punto inicial** y su sentido. Los números del visor marcan dónde empieza cada una.
3. Las **guías** son trayectorias abiertas que tocan cada sección una vez, en orden. Quedan contenidas en la superficie.

- Sin guías se crea una superficie por todas las secciones.
- Si una guía no cruza una sección, la toca dos veces o se cruza con otra, no se crea nada: nunca se sustituye por una transición sin guías.
- Con guías, los puntos iniciales no cuentan: la correspondencia la dan las guías.
- Reordenar las secciones o quitar una guía cambia los nombres de las caras; lo que las usaba queda detenido.

Los tipos del asistente y de MCP son `profile_sweep` y `guided_loft`. Estos documentos usan la versión 21.
