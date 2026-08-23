# Archie — cómo instalarlo y empezar

**Archie es un asistente que abre tu modelo de SketchUp, lo entiende, y hace
cambios cuando se lo pides hablándole normal.**

No genera casas nuevas. Trabaja sobre el proyecto que ya tienes: te dice qué
niveles tiene, qué cuartos y de cuántos metros, dónde están las fachadas y el
jardín, te señala en pantalla lo que le pidas, y modifica vanos y losas
guardando una copia antes de cada cambio.

---

## Antes de empezar

Necesitas tres cosas:

- **SketchUp de escritorio, versión 2021 o más nueva.** La versión que corre
  en el navegador no sirve — no acepta extensiones.
- **Claude Desktop**, con tu cuenta. Lo que uses se cobra a tu cuenta.
- **La carpeta que te compartieron** (`archie-beta-0.5.3.zip`).

Toma unos 10 minutos y no hay que saber nada de programación.

---

## Instalación — 3 pasos

### Paso 1 · Descomprime la carpeta

Descomprime `archie-beta-0.5.3.zip` en un lugar donde la vayas a dejar
**para siempre** — por ejemplo en `Documentos`.

> **Importante:** no la borres ni la muevas después de instalar. Claude va a
> leer los archivos de esa carpeta cada vez que lo uses. Si la mueves, Archie
> deja de funcionar.

### Paso 2 · Doble clic al instalador

Abre la carpeta que acabas de descomprimir. Adentro vas a ver dos
instaladores; **abre el de tu computadora**:

| Si usas | Dale doble clic a |
|---|---|
| **Mac** | `Instalar Archie (Mac).command` |
| **Windows** | `Instalar Archie (Windows).bat` |

Se va a abrir una ventana negra con texto. **Es normal.** No tienes que
escribir nada: sola va a instalar lo que falta y conectar Archie con Claude.
Tarda entre uno y tres minutos.

Cuando termine, esa misma ventana te va a decir en español los dos pasos que
faltan. **Déjala abierta** y sigue leyendo aquí, es lo mismo.

<details>
<summary><b>Si eres Mac y te dice que "no se puede abrir porque es de un
desarrollador no identificado"</b></summary>

Es la protección normal de macOS con archivos bajados de internet. Haz esto
una sola vez:

1. **Clic derecho** sobre `Instalar Archie (Mac).command`
2. Elige **Abrir**
3. En la ventana que aparece, vuelve a darle **Abrir**

De ahí en adelante funciona con doble clic normal.
</details>

<details>
<summary><b>Si eres Windows y aparece una pantalla azul que dice "Windows
protegió tu PC"</b></summary>

Es la protección normal de Windows con archivos bajados de internet.

1. Dale clic a **Más información**
2. Dale clic a **Ejecutar de todas formas**
</details>

### Paso 3 · Mete Archie dentro de SketchUp

Esto es lo único que se hace a mano, y es un menú de SketchUp.

> Los menús de SketchUp están en inglés aunque tengas Windows o Mac en
> español. Los nombres de abajo son literalmente lo que vas a ver.

1. Abre **SketchUp**.
2. Menú de arriba: **Extensions** → **Extension Manager**.
   *(En SketchUp 2023 y anteriores está en **Window** → **Extension Manager**.)*
3. Abajo a la izquierda hay un botón azul: **Install Extension**.
4. Te pide un archivo. Elige **`archie_sketchup_v0.5.3.rbz`**, que está en la
   carpeta que descomprimiste en el paso 1.
5. **Cierra SketchUp y vuélvelo a abrir.**

<details>
<summary><b>Si SketchUp lo rechaza porque "no está firmado"</b></summary>

Durante la beta la extensión todavía no está firmada. Se arregla en un
minuto:

1. Menú **Window** → **Preferences** (en Mac: **SketchUp** → **Settings**)
2. En la lista de la izquierda, elige **Extensions**
3. Donde dice *Extension Policy* (o *Loading Policy*), cámbialo a
   **Unrestricted**
4. Vuelve a hacer el paso 3 desde el principio
</details>

### Y por último: reinicia Claude por completo

**Cerrar la ventana de Claude no es suficiente.** Hay que salirse de verdad:

- **Windows:** busca el icono de Claude abajo a la derecha, junto al reloj
  (puede estar escondido en la flechita `^`). Clic derecho → **Quit**.
- **Mac:** busca el icono de Claude arriba a la derecha, en la barra de
  menús. Clic → **Quit**.

Vuelve a abrir Claude. **Ya está instalado.**

---

## Si Claude dice que no tiene acceso a SketchUp

Aunque hayas instalado todo bien, **Claude Desktop a veces pide encender
Archie en cada conversación**. Busca en esa conversación el icono de
herramientas o conectores y asegúrate de que **Archie esté activado**.

Es la causa número uno de *"no me funciona"*. Si el icono está encendido y
sigue sin verlo, ve a [Si algo falla](#si-algo-falla).

---

## Volver a Archie mañana

**Una vez instalado no se vuelve a instalar nunca.** Cada vez que lo quieras
usar son tres cosas:

1. **Abre SketchUp con tu modelo, y guárdalo.** Archie necesita que el archivo
   esté guardado. Trabaja sobre una copia.
2. **Abre Claude Desktop** y empieza una conversación nueva.
3. **Pregúntale si está conectado:**

   > ¿Estás conectado a SketchUp? ¿Qué modelo ves?

   Si te contesta con el nombre de tu archivo, ya estás.

**Modelo nuevo = estudiarlo una vez.** Si es un proyecto que Archie nunca vio,
pídele *"estudia el modelo"* antes de nada. Si ya lo estudió, no hace falta
repetirlo — queda guardado dentro del propio `.skp`. Si cambiaste mucha
geometría, él mismo te avisa que hay que repetirlo.

---

## Cómo queremos que lo pruebes — las 4 fases

Cada fase se apoya en la anterior.

### Fase 1 · Conecta un modelo de cliente real

Una **copia** de un proyecto tuyo de verdad, no un ejercicio. Entre más real
y "sucio", mejor: eso es lo que nos sirve.

> **Estudia el modelo que tengo abierto en SketchUp**
>
> **Descríbeme el edificio**
>
> **¿Qué tiene de raro este modelo?**

*Qué mirar:* ¿los niveles corresponden a los reales? ¿los cuartos existen y
miden más o menos lo que tú sabes? ¿te dijo algo de tu propio modelo que no
sabías?

### Fase 2 · Pásale la transcripción de la junta

Zoom y Meet exportan la transcripción de la llamada. Cópiala y pégala en
Claude tal cual, con esta instrucción:

> **Ésta es la transcripción de mi junta con el cliente. Sácame la lista de
> cambios que pidió, y para cada uno dime a qué elemento del modelo se
> refiere.**

*Qué mirar:* ¿identificó bien de qué ventana, cuarto o muro hablaba el
cliente? Cuando no esté seguro **debe decirlo** y ofrecerte candidatos, no
adivinar.

Si no tienes una junta grabada sirve igual: escríbele un párrafo como si
fuera el cliente hablando.

### Fase 3 · Ejecuta los cambios de la minuta

Uno por uno, y **pídele que te lo enseñe antes de cambiarlo**:

> **Enséñame ésa**
>
> **Ahora hazla de 1.80 de ancho por 2.10 de alto**
>
> **Regrésalo a como estaba**

*Qué mirar:* ¿la cámara llegó al elemento correcto? ¿el cambio se ve bien en
pantalla, no sólo en la respuesta? ¿un Ctrl+Z lo revierte? Y si **no pudo**:
¿te explicó por qué y te dio opciones, o sólo dijo que no?

### Fase 4 · Experimenta a tu manera

Sin guion. Pídele tres cosas que de verdad harías hoy en ese proyecto. Ésta
es la fase más valiosa: todo lo de arriba lo escribimos nosotros sabiendo qué
construimos.

> **¿Qué puedes hacer con este modelo?**

### Lo que más nos sirve que anotes

**¿Hubo alguna respuesta que sonara bien pero estuviera mal?** Un error que se
nota es un bug fácil; uno que no se nota es un problema de producto. Tú eres
el único que puede cacharlo, porque conoces tu proyecto.

---

## Cómo se usa

Abre en SketchUp un modelo **tuyo que ya hayas guardado** — de preferencia
una **copia** de un proyecto, no el original.

Luego, en Claude, escribe tal cual:

> **Estudia el modelo que tengo abierto en SketchUp**

Tarda unos segundos. Está leyendo el proyecto completo: niveles, cuartos,
muros de fachada, terreno. Eso se hace **una sola vez por modelo** — queda
guardado dentro del propio archivo.

De ahí en adelante háblale como le hablarías a un dibujante. Por ejemplo:

> **Descríbeme el edificio**
>
> **¿Qué tiene de raro este modelo?**
>
> **Enséñame el cuarto más grande de arriba**
>
> **¿Cuántos metros tiene el jardín de atrás?**
>
> **Esa ventana hazla de 1.50 de ancho por 1.80 de alto, con antepecho de 0.50**
>
> **Regrésalo a como estaba antes de ese cambio**

No hay comandos que memorizar ni palabras mágicas. Si no sabes qué pedirle,
pregúntale: **"¿qué puedes hacer con este modelo?"**.

### Cuando le pides algo, te lo enseña primero

Si le dices *"el balcón de atrás"*, Archie **mueve la cámara de SketchUp**
hasta ese balcón y lo selecciona, para que confirmes que es el que tú decías
antes de que cambie nada. Si hay varios que podrían ser, te pregunta en vez
de adivinar.

---

## Qué hace y qué todavía no

**Lo que hace hoy**

- Te dice qué tiene tu modelo: niveles, cuartos con sus metros cuadrados,
  superficie construida, jardines y accesos.
- Encuentra cosas por descripción: *"el balcón de atrás"*, *"las ventanas de
  la planta baja"*, *"el cuarto más grande de arriba"*. Con o sin acentos.
- Te señala en pantalla cualquier cuarto, muro, ventana o jardín.
- Le pone nombre a los grupos que no tenían nombre, para que tú también los
  encuentres en el Outliner de SketchUp. Los nombres que tú escribiste **no
  los toca nunca**, y los suyos se pueden quitar cuando quieras.
- Cambia vanos y losas, mueve y redimensiona elementos, corta ventanas
  nuevas, junta dos ventanas contiguas en una.
- Guarda una copia antes de cada cambio, y puedes regresar a cualquiera.
- Te encuentra errores del modelo: losas duplicadas encimadas, geometría
  degenerada, antepechos por debajo del nivel de piso.
- **Te dice qué parte del modelo no logró entender**, con metros y ubicación.

**Lo que todavía no hace**

- No sabe qué es una alberca, un coche o un mueble. Los ve como geometría sin
  clasificar y te lo dice.
- No sabe para qué sirve un cuarto, a menos que tu modelo traiga capas o
  grupos con nombre (`RECÁMARA 1`). Si no, te los reporta por tamaño y
  ubicación.
- Muros en diagonal: los puede crear, pero todavía no abre vanos en ellos.
- Si tu modelo no tiene terreno modelado, no hay jardín que encontrar.
- No exporta planos, renders ni cuantificaciones.

**Es una beta: se va a equivocar.** Lo importante es que te avisa cuando no
está seguro, en vez de inventar con confianza. Cada respuesta trae el porqué,
y al estudiar el modelo te reporta qué porcentaje logró ubicar.

> **Trabaja siempre sobre una copia de tus proyectos durante la beta.**

---

## Si algo falla

| Lo que pasa | Qué hacer |
|---|---|
| Claude dice que no ve SketchUp | ¿Está SketchUp abierto con un modelo? Revisa que en SketchUp exista el menú **Extensions → Archie**. Si no está, faltó el paso 3. |
| Claude no sabe qué es Archie | No cerraste Claude por completo (icono junto al reloj / barra de menús → **Quit**), o no corriste el instalador del paso 2. |
| Dice que el modelo no ha sido estudiado | Pídele *"estudia el modelo"*. Todo lo demás depende de ese paso. |
| Los metros o los nombres ya no cuadran | Cambiaste geometría desde el último estudio. Pídele que lo estudie otra vez. |
| Encontró pocos cuartos o ninguno | Necesita muros cerrados en planta. Modelos hechos con caras sueltas dan menos cuartos; el estudio te dice cuánto quedó fuera. |
| Quiero quitar los nombres que puso | Pídele *"quita los nombres que pusiste"*. Borra solo los suyos. |
| Dice que no puede editar algo porque es "compartido" | Es un componente repetido; cambiarlo cambiaría todas las copias. Pídele que lo separe primero. |
| Restaurar una versión tarda | Restaurar reabre el modelo. Un archivo grande tarda entre 30 y 60 segundos. Es normal. |

---

## Reportar un problema — díselo a Claude

No tienes que escribirme un correo largo. **Dile a Claude, ahí mismo:**

> **Esto salió mal: le pedí la ventana de la sala y me enseñó otra.
> Hazme un reporte para Carlos.**

Archie arma un archivo de texto con todo lo que necesito para reproducirlo:
versiones, qué modelo tenías abierto, qué entendió del modelo y qué
herramientas se llamaron antes del error. Te dice dónde quedó el archivo y tú
me lo mandas.

**No incluye tu modelo ni su geometría** — sólo medidas, versiones y qué se
llamó. Puedes abrirlo y leerlo antes de mandármelo.

Claude también te lo va a ofrecer solo cuando algo falle, así que si te
pregunta *"¿quieres que le arme el reporte a Carlos?"*, dile que sí.

**Dudas → Carlos · charlesbueso@gmail.com**

---

## Privacidad

Todo corre en tu computadora. Archie no manda tu modelo a ningún lado: Claude
Desktop habla con un servidor local y ese servidor habla con tu SketchUp, todo
dentro de tu máquina. Cada cosa que hace queda anotada en un archivo de
registro que puedes revisar cuando quieras.

Cada cambio que hace es un solo **Ctrl+Z** (Mac: **Cmd+Z**) en SketchUp, y
antes de cada uno guarda una copia automática.
