# Contornos, geometría auxiliar y regiones

En **Dibujar**, **Herramienta** decide qué hace un clic. Sin ratón, escribe U y V y pulsa **Añadir**.

| Herramienta | Efecto |
|---|---|
| Añadir vértices | Continúa el contorno del punto elegido |
| Nuevo contorno | Empieza otro contorno cerrado (3 puntos o más) |
| Punto auxiliar | 1 clic |
| Línea o eje auxiliar | 2 clics |
| Círculo auxiliar | 1 clic en el centro, con el radio indicado |
| Spline | 3 clics o más y **Terminar spline** (⌘↩) |

La lista **Contornos** permite elegir, borrar y marcar cada uno como **Auxiliar** (también cada círculo). La geometría auxiliar se dibuja con trazo y punto y la palabra «aux»: admite restricciones, pero no genera sólidos.

Si el perfil tiene varias regiones, extrusión y revolución permiten elegir varias al crearlas y generan un paso y un cuerpo por región, en un solo **Deshacer**. Relieve, corte y la edición de un paso existente usan una sola. Un paso detenido porque su región ya no existe se repara eligiendo otra en el inspector.

# Splines

Con la herramienta **Spline**, elige **Por puntos de paso** (la curva pasa por ellos) o **Por puntos de control** (le dan forma) y haz clic o escribe U y V. **Cerrada** crea un contorno; abierta crea una curva auxiliar y, en una trayectoria, continúa el recorrido desde su último punto.

- Un lado recto o arco se cambia con **Convertir en spline**; **Convertir en recta** deshace el cambio de forma.
- Los puntos se arrastran o se editan en la lista, donde también se insertan y eliminan. ⌥ + clic en la curva inserta uno.
- La tangente de un extremo se ajusta moviendo el punto vecino: arrástralo o escribe su ángulo y distancia. Con puntos de control, el ángulo es la tangente.
- **Polígono de control** y **Peine de curvatura** muestran cómo está construida y cómo se curva cada spline. El radio mínimo aparece escrito.
- En **Restringir**, G1 (misma dirección) y G2 (además misma curvatura) unen dos lados consecutivos; G0 es el vértice que ya comparten. En una trayectoria se propone G1 donde una esquina junto a una curva puede impedir el barrido.

Limitación: un cuerpo hecho con splines, también si se importó de un STEP, no admite **Vaciado**; el paso se detiene con ese motivo.

# Trayectorias 3D

Con **Trayectoria 3D…**, en el menú de bocetos, dibujas un recorrido abierto en el espacio para tubos y cables.

1. Elige el plano de trabajo y haz clic para añadir puntos, o escribe X, Y y Z en **Punto nuevo al final**. Arrastra el fondo para girar la vista.
2. Mueve el punto elegido arrastrándolo, con sus ejes de color o con sus coordenadas.
3. **Convertir en spline** curva un lado. **Tangente** suaviza la unión con el lado vecino.
4. Pulsa **Aplicar trayectoria**, selecciónala en el historial y elige **Barrido circular · Sweep…**.

La vista previa avisa si el tubo se cruza consigo mismo. Ocurre cuando el radio supera el de la curva más cerrada o cuando dos tramos quedan demasiado cerca. Reduce el radio o suaviza el recorrido.

Limitaciones: hasta 128 puntos contando los de las splines, sección circular, sin restricciones ni fórmulas en las coordenadas. Una spline de más de 32 puntos tarda más de un segundo en barrerse.

# Geometría proyectada

En el editor, elige **Proyectar**, después **Arista** o **Contorno de cara**, el cuerpo y el número. La proyección se ve en morado discontinuo antes de aceptarla. Si al abrir el boceto ya había una cara o arista de un cuerpo anterior elegida en la vista 3D (⌥ + clic para aristas), aparece preseleccionada. Todo se maneja con teclado.

Lo proyectado es una **Referencia vinculada**: morado, con icono de enlace y la marca «ref», auxiliar y de solo lectura. Admite cotas y restricciones con el resto del boceto (no Punto fijo ni Rigidez, que no le aportan nada) y sigue al cuerpo de origen al regenerar.

Cada punto y círculo proyectado recuerda de qué arista sale, así que sigue a la suya aunque cambie el orden de los huecos o el punto inicial del contorno. Un arco aparece siempre partido en dos mitades. Si una arista de origen desaparece, se sustituye por otra (por ejemplo, un hueco borrado y vuelto a dibujar) o no se puede distinguir, el boceto se detiene en lugar de pasar las cotas a otra geometría.

- **Reasignar** cambia la arista o cara de origen. Las entidades se emparejan por orden, así que revisa la vista previa. Si la nueva geometría es de otro tipo (otro número de puntos, o recta por arco), se sustituye y se pierden sus restricciones; **Deshacer** las recupera.
- **Desvincular** quita el vínculo y deja la geometría editable.
- Una referencia perdida o ambigua se marca en rojo con su motivo. El boceto queda detenido: en el inspector, **Reparar referencias del boceto**; reasigna o desvincula y aplica.

Limitaciones: no se proyectan vértices sueltos (el motor solo proyecta aristas y contornos de cara), y las caras y aristas se eligen por número, no haciendo clic en 3D con el editor abierto.

# Restricciones del boceto

En el editor de bocetos, elige **Restringir**.

1. Haz clic en puntos, segmentos, arcos o huecos para elegirlos (otro clic los quita). También puedes usar el menú **Elegir elementos**, con teclado o VoiceOver.
2. En **Añadir restricción** se activan las que admite la selección. El orden de elección importa en el ángulo (del primer segmento al segundo).
3. Las cotas (distancia, ángulo, radio y diámetro) nacen con la medida actual. Edita el valor en la lista y pulsa Intro. Una cota ligada a una fórmula muestra la fórmula y no se edita a mano.
4. Borra una restricción con su papelera. **Deshacer** también las recupera.

| Restricción | Selección |
|---|---|
| Coincidencia, horizontal, vertical, distancia | 2 puntos (vale el centro de un hueco) |
| Paralelismo, perpendicularidad, ángulo | 2 segmentos |
| Tangencia | 2 segmentos consecutivos, o segmento y hueco |
| Igualdad | 2 segmentos o 2 huecos |
| Concentricidad | 2 huecos o arcos |
| Simetría | 2 puntos y el segmento eje, que no puede pasar por ellos |
| Radio, diámetro | hueco o arco |
| Punto fijo | punto o hueco |
| Rigidez | segmento |

## Estado del boceto

| Indicador | Significado |
|---|---|
| Azul, círculo discontinuo | Subdefinido: quedan grados de libertad |
| Verde, candado | Completamente definido |
| Naranja, advertencia | Hay una restricción redundante; aparece marcada en la lista |
| Rojo, error | Incompatible: el cambio se descarta y la lista marca las restricciones en conflicto |

## Qué protegen Punto fijo y Rigidez

Ni los campos de Cuerda, Dirección, centro o radio, ni **Recortar** ni **Extender** cambian lo que sujetan: el cambio se rechaza hasta eliminar la restricción. Recortar y extender tampoco deshacen una distancia entre los extremos de un lado afectado.

## Borrar y añadir

Al borrar un punto o un hueco desaparecen sus restricciones y sus fórmulas, incluidas las del segmento que se funde con el borrado. Al añadir un punto desaparecen las del lado de cierre que se divide.
