# SwitchBar

App nativa de barra de menús para macOS que muestra el uso de varias
cuentas de Claude Code y cambia la cuenta activa con un clic o mediante una
política automática.

> **Proyecto no oficial.** SwitchBar es independiente y no está afiliado,
> respaldado ni mantenido por Anthropic. «Claude» y «Claude Code» son
> marcas de Anthropic, PBC.

[switchbar.vercel.app](https://switchbar.vercel.app) · [English version](README.md)

![Panel de SwitchBar con cuatro cuentas de Claude Code y su uso de 5 horas, semana y Fable](docs/panel.png)

## Funciones

- Barras de uso por cuenta: ventana de 5 horas, semana general y el cupo
  semanal independiente de Fable, con su hora de reinicio.
- El plan real de cada cuenta: Max o Ultra (los antiguos Max 5x y Max 20x),
  Team o Enterprise. Una cuenta Ultra verificada no tiene límite de 5 horas:
  su barra de 5 h desaparece, su etiqueta lleva un sello y SwitchBar avisa
  con una notificación en cuanto Anthropic la verifica.
- Restablecimientos de límite concedidos por Anthropic, por cuenta y con
  su fecha límite.
- Cambio de cuenta activa con un clic, con deshacer.
- Cambio automático con umbrales independientes y configurables. Se gasta
  primero el cupo que antes caduca: las cuentas con límite semanal (Max,
  Ultra y, desde noviembre de 2026, también Team) van por orden de reinicio
  semanal, empezando por una semana que no daría tiempo a gastar antes de su
  reinicio, y SwitchBar vuelve a la cuenta cuya semana antes se reinicia en
  cuanto su ventana de 5 h recupera margen. Una cuenta que no informa de su
  límite semanal (como las Team hasta noviembre de 2026) solo gasta su
  ventana de 5 h, que se recarga sin gastar semana, así que va antes que
  todas. Una Ultra verificada solo la limita su semana, medida a su
  propio ritmo semanal. Nunca elige para trabajar una cuenta que esté en un
  umbral o en su tope personal, y si ninguna tiene margen deja activa la que
  antes se recupera, para que Claude Code siga cuanto antes. Mientras
  Anthropic regala un restablecimiento, una cuenta que aún no lo ha usado se
  gasta antes de la noche en que conviene usarlo, y SwitchBar avisa de cuándo
  hacerlo. En modo autónomo
  (activado por omisión) mantiene activa la cuenta adecuada por sí sola, sin
  esperar a un límite. El panel marca la siguiente cuenta.
- Ritmo de uso (activado por omisión): SwitchBar mide a qué ritmo se gasta
  cada cuenta, cambia antes del umbral si la activa se va a agotar en menos
  de 20 minutos, evita destinos que durarían minutos y calcula hasta cuándo
  te llega el cupo entre todas las cuentas, con un aviso antes de que se
  acabe. Comparar el ritmo de cada plan estima cuánto da de verdad, algo que
  Anthropic no publica.
- Cuentas compartidas: define un tope personal (por ejemplo 70 %) para que
  la app trate la cuenta como agotada antes y deje margen a la otra persona.
- Estado público de Anthropic (status.claude.com) durante incidencias, para
  no confundir una caída del servidor con un problema local.
- Tras un `/login` manual, el cambio automático se pausa 15 minutos: tu
  elección explícita manda. Una cuenta elegida a mano se respeta durante
  cinco horas, o hasta que llegue antes a un límite, y la que dejes a mano
  va detrás de las demás cuentas con margen (no de las casi agotadas) hasta
  que se reinicie la ventana de 5 h que tenía abierta (cinco horas como
  mucho).
- Consumo y coste: tokens de Claude Code (caché incluida) y lo que habrían
  costado en el API, por día, por modelo y por cuenta, leídos de las
  transcripciones locales de Claude Code y conservados más allá de los 30
  días tras los que las borra.
- También Codex, si lo tienes en el Mac: los límites de su plan (ventana
  semanal, la de 5 h si tu plan la tiene, créditos) en el panel, y sus
  tokens y su coste equivalente en el API de OpenAI en la ventana de
  consumo. Se lee de lo que Codex anota en local tras cada respuesta;
  SwitchBar no usa tu sesión de Codex ni cambia de cuenta en él. Se puede
  desactivar en Ajustes.
- Suscripciones: cuándo se renueva cada cuenta, hasta cuándo puedes
  cancelarla sin pagar el periodo siguiente y cuánto gastas y ahorras al
  mes, para dar de baja cuentas una temporada (un viaje, un mes flojo) y
  recuperarlas después. Anthropic no informa del día de cobro de Claude,
  así que se estima con el alta de cada suscripción hasta que lo
  confirmes; el de ChatGPT es exacto si activas su consulta, que pregunta a
  OpenAI con tu sesión de Codex. Aviso 3 días antes de cada renovación, y
  el cambio automático deja de contar con una cuenta cuando la marcas como
  cancelada y termina su periodo pagado.
- Localizada en 10 idiomas. Sin telemetría de ningún tipo.

## Requisitos

- macOS 14 (Sonoma) o posterior, Apple Silicon o Intel (binario universal).
- [Claude Code](https://code.claude.com) con una o más cuentas de
  suscripción (Pro, Max o Ultra).

## Instalación

Con [Homebrew](https://brew.sh):

```sh
brew install --cask mlopezaragon/tap/switchbar
```

O a mano: descarga `SwitchBar-<versión>.dmg` desde
[Releases](../../releases), verifica su SHA-256 publicado
(`shasum -a 256 SwitchBar-<versión>.dmg`) y arrastra SwitchBar a
Aplicaciones.

La app va firmada con Developer ID y notarizada por Apple, así que se abre
sin ningún aviso de Gatekeeper. Las versiones nuevas se instalan solas a
través de un canal Sparkle firmado.

Después pulsa «Añadir cuenta», haz el login oficial con
`claude auth login --claudeai` y repite una sola vez por cuenta. A partir
de ahí, los cambios no piden contraseña ni otro login mientras la sesión
siga vigente.

## Cómo funciona — léelo antes de depender de la app

SwitchBar usa los mismos endpoints privados que el propio Claude Code (la
consulta de uso y el flujo OAuth estándar de renovación, con el client id
público de Claude Code). **No son una API pública documentada y estable.**
Anthropic puede cambiarlos o restringirlos en cualquier momento. SwitchBar
está diseñada para fallar de forma segura: conserva los últimos datos,
nunca corrompe tu sesión de Claude Code y marca las cuentas que necesitan
un nuevo login; pero no puede prometerse compatibilidad permanente.

El inicio de sesión ocurre siempre mediante el flujo oficial de Claude Code
en tu terminal y navegador; SwitchBar nunca ve tu contraseña ni ejecuta una
autorización OAuth por su cuenta.

## Modelo de seguridad

- Claude Code conserva su sesión oficial en su propia entrada del Llavero y
  en `~/.claude.json`. Al cambiar, SwitchBar sustituye únicamente los
  bloques `claudeAiOauth` y `oauthAccount`; las credenciales MCP y las
  demás claves se preservan. Además añade a `approvedAccountMoves` de
  Claude Code los pasos entre tus cuentas guardadas, para que las sesiones
  abiertas sigan con la cuenta nueva en vez de pararse con «This session
  belongs to another account» (Claude Code 2.1.339 y posteriores).
- Los perfiles guardados viven en una única entrada privada del Llavero
  propiedad de SwitchBar; `profiles.json` solo contiene metadatos no
  secretos (permisos 0600).
- El acceso al Llavero usa `/usr/bin/security` — el mismo mecanismo que
  Claude Code — y nunca amplía la ACL de una entrada.
- El ciclo de credenciales de la cuenta activa es propiedad de Claude Code:
  SwitchBar nunca rota su token, así que las terminales abiertas no quedan
  invalidadas. Solo se renuevan los perfiles inactivos, y el token rotado
  se guarda en el almacén privado. Una terminal antigua que siga con una
  cuenta inactiva no se ve afectada: Claude Code relee su entrada del
  Llavero antes de renovar y nunca presenta un refresh token que solo
  tenga en memoria.

## Privacidad

SwitchBar envía peticiones de red exclusivamente a:

- `api.anthropic.com` — consulta de uso de solo lectura por cuenta.
- `platform.claude.com` — renovación OAuth estándar de perfiles inactivos.
- `status.claude.com` — página pública de estado (sin credenciales).

Nada más sale de tu Mac. No hay telemetría, analítica, informes de fallos
ni servidores de terceros. Consulta [PRIVACY.md](PRIVACY.md).

## Compilar desde el código

```sh
make test      # ejecutar la suite de pruebas
make app       # ensamblar y firmar SwitchBar.app (universal)
make install   # copiar a /Aplicaciones
make dmg       # DMG de distribución con SHA-256
```

La compilación exige una identidad de firma estable (Developer ID o un
certificado local autofirmado); consulta `scripts/build-app.sh`. El Llavero
asocia el almacén privado de perfiles a la firma del código, de modo que
una firma ad-hoc volvería a pedir autorización tras cada build.

## Contribuir

Consulta [CONTRIBUTING.md](CONTRIBUTING.md). Problemas de seguridad: sigue
[SECURITY.md](SECURITY.md) en lugar de abrir un issue público.

## Licencia

[Apache 2.0](LICENSE). Copyright 2026 Manuel Lopera.
