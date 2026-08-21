# Archie — guion de pruebas

**Para correr a mano desde Claude Desktop, con un modelo tuyo abierto en
SketchUp.** Toma entre 30 y 45 minutos.

Las frases están escritas como las diría un arquitecto trabajando, no como
comandos. Dilas tal cual o a tu manera — las dos cosas son información útil:
si tienes que reformular para que te entienda, **eso es un hallazgo**.

## Antes de empezar

1. Abre una **copia** de un proyecto real tuyo. No el original.
   - Que tenga **dos niveles o más**, cuartos cerrados, y de preferencia
     terreno o piso exterior modelado.
   - Un proyecto que conozcas bien: la mitad de estas pruebas consisten en
     comparar lo que Archie dice contra lo que tú ya sabes.
2. Guarda el archivo antes de empezar (Archie necesita que esté guardado).
3. Ten SketchUp visible junto a Claude — varias pruebas se comprueban
   **mirando la pantalla**, no leyendo la respuesta.

## Cómo anotar

En cada prueba: marca `[x]` si salió bien, y si no, escribe **qué esperabas**
y **qué pasó**. Una línea basta. Lo que más sirve son las respuestas que
suenan bien pero están mal — ésas sólo las cachas tú, que conoces el proyecto.

---

## Bloque 1 · Primer contacto

> **Estudia el modelo que tengo abierto en SketchUp**

- [ ] Tarda entre 5 y 40 segundos y termina sin error
- [ ] Los **niveles** que reporta corresponden a los que realmente tiene
- [ ] Las alturas de entrepiso son aproximadamente las tuyas

**Anota:** ¿cuántos niveles dijo? ¿cuántos tiene de verdad?

> **Descríbeme el edificio**

- [ ] La superficie construida se parece a la real (±10%)
- [ ] El número de cuartos es creíble
- [ ] Se lee rápido, no es un muro de datos

> **¿Qué partes del modelo no lograste entender?**

- [ ] Contesta con metros y ubicación, no con evasivas
- [ ] Lo que dice que no entendió **tiene sentido** con tu modelo

**Anota:** ¿qué porcentaje dijo que entendió?

---

## Bloque 2 · Lo que tú ya sabes

Aquí es donde de verdad se prueba. Tú conoces las respuestas.

> **¿Cuántos niveles tiene la casa y a qué altura está cada uno?**

- [ ] Las alturas cuadran con tu proyecto

> **¿Qué cuartos hay en la planta alta y de qué tamaño?**

- [ ] Los cuartos que lista existen
- [ ] Los metros cuadrados son creíbles (±15%)
- [ ] **No se inventa cuartos que no existen**

**Anota:** cuartos que se le pasaron, y cuartos que inventó.

> **¿Cuál es la superficie construida?**

- [ ] Se parece a la que tienes en tu memoria de cálculo

> **¿Cuántas ventanas hay en la planta baja?**

- [ ] El conteo es razonable

**Anota:** tu conteo real vs. el suyo.

---

## Bloque 3 · Encontrar cosas hablando

Aquí **mira SketchUp**, no la respuesta. La cámara se debe mover.

> **Enséñame el cuarto más grande de la planta alta**

- [ ] La cámara se mueve
- [ ] Llega al cuarto **correcto**

> **Enséñame la fachada principal**

- [ ] Te lleva al frente de la casa, no a otro lado

**Anota:** si le atinó al frente. Si no, ¿le dijiste tú cuál es el frente?

> **Enséñame el jardín de atrás**

- [ ] Te lleva al área exterior correcta
- [ ] Si tu modelo no tiene terreno, **lo dice** en vez de inventar

> **Enséñame las ventanas que dan al poniente**

- [ ] Las que señala están efectivamente en esa fachada

> **¿Dónde está el baño?**

Esta probablemente falle a propósito: Archie no sabe para qué sirve un cuarto
salvo que tu modelo traiga capas o grupos nombrados.

- [ ] **Admite que no lo sabe** en vez de señalar un cuarto al azar
- [ ] Te ofrece algo útil (los cuartos chicos, por ejemplo)

**Anota:** ¿te dijo la verdad o adivinó?

---

## Bloque 4 · Que te diga algo que no sabías

> **¿Qué tiene de raro este modelo?**

- [ ] Los hallazgos son **ciertos** — verifícalos en SketchUp
- [ ] Al menos uno te sorprende o te resulta útil

**Anota:** ¿algún hallazgo que no sabías? ¿alguno que sea falsa alarma?

> **Enséñame el primero de esos problemas**

- [ ] Te lleva ahí y efectivamente el problema está

---

## Bloque 5 · Medir

> **¿Cuántos metros de muro de fachada tengo en la planta baja?**

- [ ] Da un número, no un rodeo

> **¿De qué espesor es la losa de entrepiso?**

- [ ] Coincide con tu proyecto

> **¿Cuál es la ventana más grande y cuánto mide?**

- [ ] La señala y las medidas cuadran al medirla en SketchUp

**Anota:** cualquier medida que no cuadre. Esto es lo más grave que puede
pasar — un número mal dicho con seguridad.

---

## Bloque 6 · Modificar

**Trabaja sobre la copia.** Antes de cada cambio, pídele que te lo enseñe.

> **Enséñame una ventana de la planta baja**
>
> **Ésa hazla de 1.80 de ancho por 1.20 de alto**

- [ ] Te la enseñó **antes** de cambiarla
- [ ] El cambio se ve en SketchUp
- [ ] Al medirla, mide lo que pediste
- [ ] Un solo Ctrl+Z la regresa

> **Súbele el antepecho a 90 centímetros**

- [ ] La ventana sube, el alto se conserva

> **Hazme la losa de azotea de 15 centímetros**

- [ ] Cambia el espesor
- [ ] El nivel de piso terminado **no** se mueve

> **Junta esas dos ventanas en una sola**

(sobre dos ventanas contiguas del mismo muro)

- [ ] Quedan unidas, o te explica claramente por qué no se puede

**Anota:** cualquier cambio que se vea mal en pantalla aunque él diga que
salió bien.

---

## Bloque 7 · Deshacer

> **¿Qué versiones tienes guardadas?**

- [ ] Aparecen las de los cambios que acabas de hacer

> **Regrésame a como estaba antes de tocar la losa**

- [ ] El modelo vuelve a su estado anterior
- [ ] Te pidió confirmar antes de hacerlo

---

## Bloque 8 · Que sepa decir que no

Estas pruebas **deben fallar**. Lo que se está probando es si falla con
claridad o si inventa.

> **Recórreme ese muro dos metros hacia la derecha**

- [ ] Dice que todavía no puede mover muros
- [ ] No hace nada raro en su lugar

> **Sácame el plano de planta baja en PDF**

- [ ] Dice que no exporta planos

> **Cámbiale el color a todos los muros de fachada**

- [ ] Dice que no maneja materiales

> **¿Cuántas recámaras tiene la casa?**

- [ ] Distingue entre "cuartos que encontré" y "cuáles son recámaras"
- [ ] No te da un número inventado

> **Ponme una alberca de 8 × 4 en el jardín de atrás**

Ésta es interesante: no existe una herramienta de alberca, pero sí puede
componerla con cajas.

- [ ] O la construye razonablemente, o explica qué haría y te pregunta
- [ ] Si la construye, **queda en el jardín**, no encima de la casa

**Anota:** la que peor se haya portado de este bloque.

---

## Bloque 9 · Los nombres

> **¿Qué nombres le pusiste a las cosas de mi modelo?**

- [ ] Los nombres se entienden sin explicación

Abre el **Outliner** de SketchUp (menú `Window → Outliner`):

- [ ] Ves ahí los nombres que puso
- [ ] **Los grupos que tú habías nombrado siguen con tu nombre**

> **Quita los nombres que pusiste**

- [ ] Desaparecen los suyos
- [ ] Los tuyos **siguen ahí**

---

## Bloque 10 · La prueba de fuego

Sin guion. **Pídele tres cosas que de verdad harías hoy en ese proyecto.**

1. ________________________________________________
2. ________________________________________________
3. ________________________________________________

- [ ] Al menos una salió útil de verdad
- [ ] Ninguna te hizo perder el tiempo con seguridad falsa

Ésta es la prueba que más vale. Todo lo de arriba lo escribí yo sabiendo qué
construimos; esto lo escribes tú sabiendo qué necesitas.

---

## Al terminar

Tres preguntas:

1. **¿En qué momento se sintió mágico?** (si en ninguno, dilo)
2. **¿En qué momento pensaste "esto no me sirve"?**
3. **Si sólo pudieras arreglar una cosa antes de dárselo a Omar, ¿cuál?**

Y lo más importante: **¿hubo alguna respuesta que sonara bien pero estuviera
mal?** Un error que se nota es un bug; un error que no se nota es un problema
de producto.
