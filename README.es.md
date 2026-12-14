# Tandem

[English](README.md) · **Español**

[![ci](https://github.com/RyokCR/Tandem/actions/workflows/ci.yml/badge.svg)](https://github.com/RyokCR/Tandem/actions/workflows/ci.yml)

Tandem es una pizarra colaborativa: varias personas comparten una pizarra mediante un enlace, dibujan en ella y ven los cursores y trazos de los demás casi en tiempo real. Está hecha en Flutter como proyecto de portfolio.

**Demo en vivo:** https://tandem.ryokwr.workers.dev

## Acerca de

Tandem es una pizarra compartida que puedes abrir al instante. No hay cuentas ni registro: al abrir la app obtienes una pizarra nueva con su propio enlace, y cualquiera a quien se lo envíes estará en la misma pizarra un momento después, viendo tu puntero y tus trazos mientras dibujas.

Por dentro, cada sala es un Durable Object de Cloudflare al que cada participante se conecta mediante un WebSocket. El servidor decide el orden de cada cambio, así que todas las pizarras de la sala acaban siendo iguales, mientras que lo que tú dibujas aparece al momento, sin esperar. Los objetivos de latencia se miden sobre el sistema desplegado, no en un portátil: en la versión actual, desde un runner de GitHub, los demás participantes ven el movimiento de un cursor en 86.0 ms p95, cada punto de un trazo en 101.3 ms p95 y un borrado en una pizarra llena de 500 trazos en 89.6 ms p95 (objetivo de cada uno: 250 ms). Todo funciona en planes gratuitos, a $0 al mes.

Se construye spec a spec con Spec Driven Development: cada funcionalidad empieza como una spec escrita con requisitos verificables, luego un plan y una lista de tareas, se implementa con los tests primero y se valida requisito a requisito, con agentes de IA que planifican, implementan y revisan bajo aprobación humana en cada paso (ver [Cómo está hecho](#cómo-está-hecho)).

## Prueba la demo

1. **Abre https://tandem.ryokwr.workers.dev.** Obtienes una pizarra nueva y vacía, y la barra de direcciones cambia al enlace propio de esa pizarra. El estado muestra "Connecting…" (conectando), y luego "Connected" (conectado).
2. **Invita a alguien.** Copia el enlace de la barra de direcciones (no hay botón de copiar) y ábrelo en otra pestaña, otro navegador u otro dispositivo. Cada participante recibe un color de cursor; verás el cursor de la otra persona en cuanto mueva su puntero sobre la pizarra.
3. **Dibuja.** Pulsa y arrastra con el ratón. Elige uno de los 10 colores (el tuyo empieza siendo el color de tu cursor) y "Thin", "Medium" o "Thick" (fino, medio o grueso). Los controles de la barra de herramientas también funcionan con el teclado; para dibujar hace falta un puntero. Los trazos aparecen en la otra pizarra mientras se dibujan, y quien se una más tarde ve la pizarra completa.
4. **Borra.** Selecciona el control de la goma, a continuación de los grosores, y elige "Small", "Medium" o "Large" (pequeña, mediana o grande). Al pulsar y arrastrar se elimina cada trazo completo que toque la goma, sea de quien sea. Vuelve a seleccionar la goma, o cualquier color o grosor, para volver a dibujar.

Con lo que te puedes encontrar:

- **Sala llena.** Una pizarra admite 10 participantes. El 11.º ve "This board is full. Reload the page later to try again, or start a new board." (la pizarra está llena; recarga la página más tarde para volver a intentarlo, o crea una pizarra nueva) con un botón "Start a new board" (crear una pizarra nueva).
- **Límite de trazos.** Una pizarra admite 500 trazos. A partir de ahí ves "No more strokes can be added to this board." (no se pueden añadir más trazos a esta pizarra); borrar trazos vuelve a dejar sitio.
- **No se guarda nada.** Una pizarra solo dura mientras haya alguien en ella. Cuando todos se han ido, su enlace abre una pizarra nueva y vacía.

## Limitaciones conocidas

- Los navegadores compatibles son Chrome, Edge y Firefox de escritorio. En móviles y pantallas táctiles funciona en la medida de lo posible.
- Si se corta la conexión, "Reconnecting…" (reconectando) puede tardar hasta unos 30 segundos en aparecer. Después la pestaña lo reintenta sola, cada 1 a 10 segundos durante los primeros 5 minutos y luego más o menos una vez por minuto; si entretanto otras 10 personas han llenado la pizarra, espera a que quede un sitio libre. Una pestaña que nunca ha llegado a conectarse sigue en "Connecting…" (conectando) y todavía no permite dibujar.
- Los cambios aún no enviados solo existen en la pestaña abierta: al recargarla o cerrarla se pierden. El navegador normalmente pregunta antes de salir, pero no si se cierra por un fallo, ni por los cambios enviados por una conexión que se ha cortado sin que la pestaña lo haya notado todavía.
- Si la sala termina mientras estás desconectado (no queda nadie conectado, o el servidor se reinicia), se pierden los trazos que el servidor ya tenía completos. Tu pestaña vuelve a una pizarra nueva y envía solo los trazos tuyos que el servidor no había recibido por completo.
- Si la pizarra ya tiene 500 trazos cuando llega un trazo tuyo tras reconectar, ese trazo se rechaza y desaparece de tu pizarra, con el aviso del límite de trazos.
- Borrar en una pizarra muy llena puede tardar alrededor de un segundo en repintarse, y unos segundos en una máquina sin GPU.

## Funcionalidades

Las specs y la documentación enlazadas están en inglés.

- **Salas compartidas por enlace con cursores en vivo** ([spec 001](specs/001-shared-room-live-cursors/spec.md)). Al abrir la app se crea una pizarra nueva y vacía con su propio enlace; quien abra ese enlace entra en la sala y ve moverse el puntero de todos. Hasta 10 participantes por sala.
- **Trazos a mano alzada con colores y grosores** ([spec 002](specs/002-freehand-strokes/spec.md)). 10 colores y tres grosores (fino, medio, grueso); todos ven los trazos de todos mientras se dibujan. Hasta 500 trazos por sala.
- **Goma** ([spec 003](specs/003-eraser/spec.md)). Elimina trazos completos, sean de quien sean, con uno de tres tamaños de goma; borrar deja sitio para trazos nuevos.
- **Reconexión automática** ([spec 004](specs/004-reconnecting/spec.md)). Si se corta la conexión, el estado muestra "Reconnecting…" (reconectando) y puedes seguir dibujando y borrando. Cuando la pestaña vuelve a unirse, muestra la pizarra actual de la sala y envía los cambios que el servidor no había recibido.

## Stack

- **Cliente:** Flutter, versión web (Android previsto).
- **Servidor:** TypeScript sobre Cloudflare Workers + Durable Objects, un Durable Object por sala; la pizarra de una sala vive en su memoria mientras haya alguien en ella. La clase usa almacenamiento SQLite (el plan Free lo exige), pero todavía no se escribe nada en él; guardar pizarras llegará en una spec posterior.
- **Hosting:** el mismo Worker sirve la versión web de Flutter. Funciona en el plan gratuito, a $0 al mes.
- **CI/CD:** GitHub Actions para CI, despliegue y medición.

## Primeros pasos

Requisitos previos: Flutter 3.44.2 (la versión fijada en CI y en el despliegue) y Node 24.

```sh
npm install
flutter pub get
```

Ejecutar en local (compila la app web de Flutter y luego `wrangler dev` la sirve junto con el Worker):

```sh
npm run dev
```

Después abre http://localhost:8787.

Tests (la comprobación que se ejecuta tras cada tarea y en CI):

```sh
flutter analyze
flutter test
npm test
```

`npm test` ejecuta vitest con un proyecto `workers` dentro de workerd y un proyecto `node`.

**Windows:** si la política de ejecución de PowerShell bloquea `npm.ps1`/`npx.ps1`, usa `npm.cmd` y `npx.cmd`.

## Despliegue

Ambos workflows se lanzan a mano desde la pestaña Actions, sobre `main`:

- **deploy** (`.github/workflows/deploy.yml`) compila la app web, ejecuta `wrangler deploy` y comprueba la dirección pública con `tools/check-deployed.mjs`.
- **measure** (`.github/workflows/measure.yml`), tras un deploy correcto, mide la latencia y el tiempo de carga frente a los objetivos de las specs con `tools/measure.mjs`.

Necesitan los secrets del repositorio `CLOUDFLARE_API_TOKEN` y `CLOUDFLARE_ACCOUNT_ID`. Alternativa en local: `npm run deploy` tras un `npx wrangler login` inicial.

## Estructura del proyecto

```
lib/                 Cliente Flutter (pantalla de la pizarra, conexión a la sala, trazos)
server/              Worker de Cloudflare y Durable Object de la sala (src/) y sus tests (test/)
protocol/            Esquema de mensajes compartido por cliente y servidor; `npm run gen` regenera el código
tools/               Scripts de comprobación del sitio desplegado y de medición
test/                Tests de Flutter
specs/               Una carpeta por spec: spec.md, plan.md, tasks.md
docs/                Constitución del proyecto y notas de hosting
.github/workflows/   ci, deploy y measure
```

## Cómo está hecho

Tandem sigue Spec Driven Development: no hay código sin una spec, un plan y una lista de tareas aprobados, cada uno contrastado con la [constitución](docs/constitution.md). Las specs están en [`specs/`](specs/). El flujo de trabajo funciona con un agente coordinador y los subagentes planner, implementer y reviewer, configurado tanto para Claude Code ([`.claude/`](.claude/)) como para OpenCode ([`.opencode/`](.opencode/)); las decisiones se registran en [`MEMORY.md`](MEMORY.md).
