# PDF Mac

<img src="docs/capturas/icono.png" alt="Icono de PDF Mac: una hoja blanca y otra de cristal delante, sobre fondo rojo" width="128">

App nativa para macOS, hecha en SwiftUI, con treinta y siete herramientas para trabajar
con PDF: unir, dividir, comprimir, reconocer texto, convertir (también a
Markdown), proteger, firmar, rellenar formularios, corregir el texto de una página, escribir encima y alguna más. La idea viene de servicios web como iLovePDF, con una diferencia
importante: aquí todo se hace en el propio Mac. Ningún archivo se sube a
internet, así que se puede usar con documentos que no deberían salir del
ordenador.

![Ventana principal de PDF Mac con las categorías en la barra lateral y las herramientas](docs/capturas/inicio.jpg)

> Estado: versión 0.1.29, en desarrollo. Es un proyecto personal; funciona y
> tiene 404 pruebas automáticas, pero quedan cosas sin comprobar a mano (ver
> [Limitaciones](#limitaciones-conocidas)).

## Índice

- [Herramientas](#herramientas)
- [Cómo trata tus archivos](#cómo-trata-tus-archivos)
- [Requisitos](#requisitos)
- [Instalación y compilación](#instalación-y-compilación)
- [Uso](#uso)
- [Cómo funciona cada herramienta](#cómo-funciona-cada-herramienta)
- [Arquitectura](#arquitectura)
- [Pruebas](#pruebas)
- [Versiones](#versiones)
- [Limitaciones conocidas](#limitaciones-conocidas)
- [Programas externos y licencias](#programas-externos-y-licencias)
- [Diario de desarrollo](#diario-de-desarrollo)
- [Licencia](#licencia)

## Herramientas

Las categorías están en la barra lateral, que se puede ocultar. Cada herramienta
está en una, y «Todos» las muestra todas. El buscador mira en todas a la vez, sin
fijarse en tildes ni mayúsculas, y Return abre la primera.

| Categoría | Herramienta | Qué hace | Motor |
|---|---|---|---|
| Ordenar PDF | Unir PDF | Junta varios PDF en uno, en el orden que elijas | PDFKit |
| | Dividir PDF | Separa páginas o rangos («1-3, 5, 8-») en archivos distintos | PDFKit |
| | Rotar páginas | Gira una página o el documento entero | PDFKit |
| | Organizar páginas | Reordena, gira y borra páginas con miniaturas | PDFKit |
| | Insertar páginas | Mete páginas en blanco o de otro PDF, o intercala anversos y reversos | qpdf |
| | Varias páginas por hoja | Junta 2, 4, 6, 9 o 16 páginas en cada hoja, o monta un folleto para doblar | PDFKit |
| Optimizar PDF | Comprimir PDF | Reduce el tamaño con tres perfiles fijos o uno a medida | Ghostscript |
| | Reparar PDF | Recupera lo que se pueda de un PDF dañado o que no se abre | qpdf, Ghostscript |
| | Mejorar escaneos | Endereza las páginas torcidas, quita el borde negro y blanquea el papel | Quartz, Accelerate, qpdf |
| | Reconocer texto (OCR) | Hace buscable y copiable el texto de un escaneo | Vision |
| | Procesar varios PDF | Hace una o varias tareas (OCR, comprimir, limpiar, PDF/A) a carpetas enteras | Los de cada tarea |
| Convertir PDF | PDF a imagen | Exporta páginas a JPG o PNG (72 a 600 ppp) | PDFKit, ImageIO |
| | Extraer imágenes | Saca las fotos y gráficos que lleva el PDF, con su calidad original | Quartz, ImageIO |
| | Imagen a PDF | Convierte fotos o escaneos (JPEG, HEIC, PNG, TIFF…) en un PDF | Quartz |
| | Office a PDF | Convierte Word, Excel, PowerPoint y OpenDocument | LibreOffice |
| | HTML a PDF | Guarda una página web o un archivo HTML como PDF | Ninguno (WebKit) |
| | PDF a Markdown | Texto limpio en `.md` con títulos, tablas, listas y enlaces, listo para pegar en un LLM | Vision, PDFKit |
| | Extraer tablas | Pasa las tablas del PDF a Excel o CSV, también las escaneadas | Vision, PDFKit |
| | PDF a Word | Un `.docx` para editar, con títulos, listas, tablas e imágenes | Vision, PDFKit |
| | Traducir PDF | Pasa el texto a otro idioma en el propio Mac, con cada cosa en su sitio | qpdf, Translation, Vision |
| | Convertir a PDF/A | Formato de archivo para guardar a largo plazo (PDF/A-2b) | Ghostscript, qpdf, veraPDF |
| Seguridad PDF | Proteger con contraseña | Pone o quita la contraseña y los límites de impresión y copia | qpdf (AES-256) |
| | Firmar | Dibujas tu firma una vez y la colocas en la página que quieras | PDFKit |
| | Firmar con certificado | Firma digital con un certificado del Llavero, y comprueba las que ya trae el PDF | Security y qpdf |
| | Censurar PDF | Tapa nombres, DNI, teléfonos u otras zonas sin que quede nada debajo | PDFKit, Vision |
| | Limpiar datos ocultos | Quita autor, fechas, comentarios, adjuntos, JavaScript y versiones anteriores que no se ven | qpdf |
| Editar PDF | Marca de agua | Pone un texto como «CONFIDENCIAL» en todas las páginas | PDFKit |
| | Numerar páginas | Añade el número de página donde elijas | PDFKit |
| | Recortar PDF | Quita márgenes o deja solo la zona que elijas | PDFKit |
| | Cambiar tamaño de página | Lleva todas las páginas a A4, Carta u otro papel sin deformarlas | qpdf |
| | Editar marcadores | Crea o cambia el índice que sale en la barra lateral del lector | qpdf, Vision |
| | Rellenar formularios | Escribe en los campos de un impreso PDF y guarda una copia | PDFKit, qpdf |
| | Crear formularios | Pone campos, casillas y listas en un PDF para que otros lo rellenen | qpdf, PDFKit |
| | Editar texto | Corrige, cambia de aspecto o borra el texto que ya está en la página | qpdf, Core Text, Vision |
| | Añadir texto | Escribe, marca casillas o pon imágenes y flechas en cualquier sitio de la página | PDFKit, Core Text |
| Revisar PDF | Comparar PDF | Marca las diferencias de texto entre dos versiones | PDFKit, Vision |
| | Subrayar y comentar | Resalta, subraya o tacha texto y pon notas que se pueden cambiar después | PDFKit |

![Comprimir PDF con el panel de análisis y la comparación de perfiles](docs/capturas/comprimir.jpg)

*Comprimir analiza el PDF (imágenes, resolución, fuentes) y puede probar los
cuatro perfiles sin guardar nada, para ver cuánto ocuparía con cada uno.*

## Cómo trata tus archivos

- **Nada sale del Mac.** No hay servidor, cuentas ni estadísticas de uso. Los
  programas externos (Ghostscript, qpdf, veraPDF, LibreOffice) se ejecutan en
  local como procesos aparte.
- **El original nunca se toca.** El resultado siempre es un archivo nuevo, y
  la app se niega a guardar encima de uno de los archivos de entrada. Dónde se
  guarda depende de la herramienta:
  - Junto al original, con un sufijo: OCR (`-ocr`), PDF/A (`-pdfa`), marca de
    agua (`-marca`), numeración (`-numerado`), firma (`-firmado`), firma con certificado (`-firmado-digital`),
    comentarios (`-comentado`), traducción (el idioma, como `-es`) y contraseñas (`-protegido` o `-sin-contrasena`).
  - Junto al original, con el mismo nombre y extensión `.pdf`: Office a PDF.
  - En la carpeta que elijas: Comprimir (`-comprimido`), Procesar varios PDF
    (`-procesado`), Dividir y PDF a imagen.
  - Donde digas en el cuadro de guardar: Unir, Rotar, Organizar, Insertar páginas e Imagen a PDF.

  Nunca se pisa un archivo que ya existe: si el nombre está ocupado, se usa
  `informe (2).pdf`.
- **Se comprueba antes de guardar.** El resultado se escribe primero en un
  archivo temporal, se vuelve a abrir y se revisa: que tenga las mismas
  páginas, que la compresión realmente haya reducido algo, que la página
  firmada haya cambiado, que el PDF protegido pida contraseña… Si algo no
  cuadra, se borra y se avisa. Cancelar a mitad no deja archivos a medias.
- **Las contraseñas no quedan a la vista.** A qpdf se le pasan por la entrada
  estándar, no como argumentos, así que no aparecen en la lista de procesos.
- **La firma se guarda solo en tu usuario**, en
  `~/Library/Application Support/local.pdfmac.app/Firma/firma.json`, con
  permisos 0600.

## Requisitos

- Mac con Apple Silicon (arm64).
- macOS 27 o posterior.
- Xcode 27 y [XcodeGen](https://github.com/yonaskolb/XcodeGen) para compilar.
- [Homebrew](https://brew.sh) para instalar los programas externos.

Programas externos, según las herramientas que quieras usar:

| Programa | Para qué | Instalación | Tamaño aprox. |
|---|---|---|---|
| Ghostscript | Comprimir, Reparar y PDF/A, también en «Procesar varios PDF» | `brew install ghostscript` | 200 MB |
| qpdf | Insertar páginas, contraseñas, Reparar, PDF/A, casillas de formularios, limpiar datos ocultos, mejorar escaneos, traducir, editar texto y firmar con certificado | `brew install qpdf` | 20 MB |
| veraPDF | Validar PDF/A (opcional) | `brew install verapdf` | 410 MB con Java |
| LibreOffice | Office a PDF | `brew install --cask libreoffice` | 810 MB |

Unir, dividir, rotar, organizar, OCR, PDF ↔ imagen, PDF a Markdown,
extraer tablas, PDF a Word, marca de agua, numeración y firma dibujada solo usan frameworks de macOS: funcionan sin instalar nada.
Si falta un programa, la app avisa con el comando para instalarlo. Sin
veraPDF, PDF/A convierte igualmente pero marca el resultado como «sin validar».

## Instalación y compilación

```bash
git clone https://github.com/pafleraf/pdf-mac.git
cd pdf-mac
brew install ghostscript qpdf verapdf xcodegen
brew install --cask libreoffice
xcodegen generate
open PDFMac.xcodeproj
```

El proyecto de Xcode no está en el repositorio: se genera a partir de
`project.yml` con XcodeGen. Si cambias `project.yml` o añades archivos,
vuelve a ejecutar `xcodegen generate`.

Para compilar desde la terminal sin abrir Xcode:

```bash
xcodebuild build -project PDFMac.xcodeproj -scheme PDFMac -destination 'platform=macOS,arch=arm64' -derivedDataPath build
```

La app queda en `build/Build/Products/Debug/PDF Mac.app`. Se firma en local
(ad hoc), sin cuenta de desarrollador, y no usa sandbox porque tiene que lanzar
Ghostscript y el resto de programas como procesos externos.

## Uso

1. Elige una herramienta en la ventana principal. La barra lateral filtra por
   categoría y la app recuerda la última que elegiste.
2. Arrastra los archivos a la ventana o haz clic para elegirlos.
3. Ajusta las opciones; muchas herramientas tienen vista previa que se rehace
   al cambiar un ajuste.
4. Pulsa el botón azul de arriba a la derecha. El progreso y el resultado salen
   abajo. Según cuál sea, el archivo se guarda
   junto al original o te pregunta dónde (ver
   [Cómo trata tus archivos](#cómo-trata-tus-archivos)).

Comprimir y PDF a imagen recuerdan sus ajustes entre usos, y la firma se
guarda para la próxima vez.

## Cómo funciona cada herramienta

Este es un resumen. Las mediciones, las alternativas descartadas y los
detalles de cada decisión están en el [diario de desarrollo](docs/DIARIO.md).

### Ordenar: unir, dividir, rotar y organizar

Con PDFKit. Rotar y Organizar trabajan sobre el documento abierto, así que
conservan título y marcadores. Dividir acepta rangos como `1-3, 5, 8-` y avisa
de los que no tienen sentido (`0`, `4-2`, páginas que no existen). Los PDF
dañados o con contraseña se rechazan con un aviso claro.

### Insertar páginas

Tiene dos modos:

- **Insertar.** Pulsa un hueco entre dos miniaturas, o una página para insertar detrás, y mete
  páginas en blanco o de otro PDF, todas o un rango como `1-3, 5`. Las blancas miden lo mismo
  que la página de al lado. Se pueden hacer varias inserciones antes de guardar, quitarlas,
  deshacer y rehacer.
- **Intercalar anversos y reversos.** Para escáneres de una sola cara: alterna las páginas de dos
  PDF. «Los reversos están al revés» es para cuando se da la vuelta al taco entero. Si no hay
  las mismas páginas, avisa y deja las que sobran al final.

El título, los marcadores y los límites de impresión son los del PDF principal (el de los
anversos, al intercalar). Los campos de formulario con el mismo nombre se separan, para que los
datos no se mezclen. Antes de guardar se compara cada página con la suya de partida.

### Varias páginas por hoja

![Cuatro páginas de una guía ficticia en una hoja](docs/capturas/hojas.jpg)

Hay dos formas de juntar páginas, con vista previa de cada hoja:

- **2, 4, 6, 9 o 16 por hoja.** En A4, Carta o el tamaño del original. La
  orientación automática elige la que deja las páginas más grandes, y se
  pueden leer por filas o por columnas.
- **Folleto para doblar.** Dos páginas por cara, en el orden que queda bien al
  doblar (con ocho páginas: 8-1, 2-7, 6-3 y 4-5). Si no son múltiplo de cuatro,
  las últimas quedan en blanco. Se imprime por las dos caras, girando por el
  borde corto. Con «Como el original», el papel mide el doble de ancho que
  una página.

El margen y un borde fino alrededor de cada página son opcionales. Las páginas
de otro tamaño se centran sin deformarse, y las giradas salen giradas, como se
ven en Vista Previa.

El texto sigue siendo texto y las imágenes no pierden calidad. Las notas y los
campos rellenos se dibujan como se ven, pero en la copia ya no se pueden
editar, y los enlaces y los marcadores no funcionan. Antes de dar la copia por
buena se comprueba el número de hojas y que una palabra de cada página esté en
su sitio (en las páginas sin texto no se puede mirar).

Se guarda junto al original como `informe-por-hoja.pdf` o
`informe-folleto.pdf`.

### Comprimir

Ghostscript con perfiles propios, no los predefinidos (`/screen` estropeaba el
texto escaneado y perdía tildes):

| Perfil | Imágenes | Para qué |
|---|---|---|
| Pantalla | 150 ppp, JPEG de calidad media | Ver en pantalla y enviar por correo |
| Impresión | 300 ppp, JPEG de calidad alta, colores sin convertir | Imprimir |
| Sin pérdida | No toca las imágenes, solo reorganiza el archivo | Ahorrar algo sin perder nada |
| Personalizado | Resolución, calidad y color a elegir | Casos concretos |

Reducción medida con el corpus de prueba:

| Archivo | Original | Pantalla | Impresión | Sin pérdida |
|---|---|---|---|---|
| Fotos de móvil (6 páginas) | 33,6 MB | 0,17 MB | −86 % | no reduce |
| Escaneo en gris (4 páginas) | 2,05 MB | −51 % | crecería: no se guarda | −14 % |
| Texto, gráfico e imágenes | 37,1 MB | 0,19 MB | −74 % | −30 % |
| Imprenta CMYK | 15,4 MB | 0,08 MB | −74 % | −10 % |

Antes de comprimir, un analizador propio recorre el PDF y explica qué ocupa
espacio (imágenes, su resolución, su color, las fuentes) y qué hará cada
perfil. «Probar perfiles» comprime con los cuatro sin guardar y muestra el
tamaño real. Si un perfil no reduce al menos un 1 %, no se guarda nada.

Cada copia se compara con el original. Si se ha perdido algo (texto, enlaces, notas,
marcadores, campos de formulario, la firma digital o la contraseña de permisos),
sale un aviso en naranja debajo del nombre.

### Reparar PDF

![Reparar PDF tras recuperar un PDF con una página dañada](docs/capturas/reparar.jpg)

Guarda una copia con `-reparado` junto al original. Prueba dos programas:

1. **qpdf** rehace el índice interno del archivo (la tabla que dice dónde
   está cada objeto), que es lo que más se rompe cuando una descarga se corta
   o un programa guarda mal. Conserva marcadores, formularios y metadatos.
2. Si qpdf falla o avisa de daños, también **Ghostscript**, que lee el
   archivo como puede y lo reescribe entero. Recupera más (un archivo cortado,
   por ejemplo), pero puede perder formularios.

Se queda el que recupere más páginas con algo dibujado; si empatan, qpdf. El
aviso dice qué programa se usó y cuántas páginas salen en blanco. Un PDF sin
daños se guarda igual, reescrito por qpdf, y el aviso lo dice.

Lo que no esté en el archivo no se recupera: si se perdió el contenido de una
página, sale en blanco. Un PDF con contraseña hay que desprotegerlo antes.

### Mejorar escaneos

Mira cada página, dice qué le pasa y enseña el antes y el después. Guarda una copia
con `-mejorado` junto al original. Hace tres cosas, que se pueden apagar por separado:

- **Enderezar.** Busca la inclinación que mejor separa las líneas de texto o de una
  tabla, hasta 10°. Se puede corregir a mano en cada página.
- **Quitar el borde negro.** Pinta de blanco lo negro que toca el filo. La hoja no se
  recorta: conserva su tamaño.
- **Blanquear el papel.** Calcula el color del papel en cada sitio y lo lleva a blanco,
  con sus sombras. El lápiz y los sellos se conservan. Si la página parece llevar una
  foto, el fondo no se toca salvo que se pida.

Las páginas que parecen vacías salen en miniatura, sin marcar: se quita solo lo que se
elija. Si un marcador llevaba a una página quitada, pasa a la siguiente.

Solo cambian las páginas que son una imagen entera; las demás quedan como estaban. Los
escaneos en blanco y negro puro lo siguen siendo, a un bit por punto. Si la página tenía
texto reconocido y se gira, se reconoce de nuevo para que coincida. Con enlaces, notas o
campos no se endereza, porque no se moverían con la imagen.

### Reconocer texto (OCR)

Con Vision (reconocimiento preciso, español e inglés). Cada página sin texto se
dibuja a 300 ppp, se reconoce y el texto se añade como capa invisible encima,
línea a línea, ajustado a la inclinación. La página se ve igual píxel a píxel y
las imágenes conservan sus bytes. Las páginas que ya tienen texto no se tocan.
Unos 0,3 s por página; la primera vez en un Mac puede tardar casi un minuto
mientras el sistema prepara el modelo.

### Procesar varios PDF

![Procesar varios PDF tras pasar una carpeta ficticia con ocho archivos](docs/capturas/lotes.jpg)

Hace las mismas tareas a muchos PDF seguidos. Admite archivos sueltos y carpetas,
con sus subcarpetas o sin ellas. Se marcan una o varias tareas y siempre se hacen
en este orden:

1. **Reconocer texto**, mientras las imágenes tienen toda su calidad.
2. **Comprimir**, con el perfil Pantalla, Impresión o Sin pérdida.
3. **Limpiar datos ocultos**, después de comprimir porque Ghostscript vuelve a
   escribir algunos. Los marcadores se quedan, salvo que se pida quitarlos.
4. **Convertir a PDF/A**, al final para que nada lo cambie después.

De cada PDF sale una sola copia, con `-procesado`, donde elijas. Las de
una carpeta van a otra nueva («Actas» da «Actas-procesado») con las mismas subcarpetas,
para no mezclarlas con los originales. Al recorrer carpetas se saltan las copias de
otras tandas. Si ninguna tarea tenía nada que hacer, se copia tal cual. Un
archivo que falla se marca con el motivo y los demás siguen; de ese no se guarda
nada. Al cancelar se conservan las copias ya terminadas.

La copia se compara con el original y se marca «para revisar» si faltan texto,
enlaces, notas, marcadores o campos de formulario, si el original llevaba una firma
digital o si pierde la contraseña de permisos. «Guardar informe…» deja un CSV con
lo que ha pasado en cada archivo.

### PDF a imagen e Imagen a PDF

Sin Ghostscript, con PDFKit, Quartz e ImageIO.

- **PDF a imagen:** JPG o PNG a 72, 150, 300 o 600 ppp, de todas las páginas
  o de un rango. Varias imágenes van en una carpeta, con números con ceros
  (`informe-p03.jpg`) para que se ordenen bien.
- **Imagen a PDF:** una imagen por página, en A4, Carta o al tamaño de la
  imagen, con tres márgenes. Los JPEG pasan tal cual, sin recomprimir. Respeta
  la orientación de las fotos del móvil y los TIFF de varias páginas.

### Extraer imágenes

![Extraer imágenes de un PDF con seis fotos](docs/capturas/extraer-imagenes.jpg)

Saca las imágenes que lleva el PDF dentro, tal como están guardadas, a una
carpeta nueva junto al original («informe-imagenes»). Los nombres llevan la
página y el orden: `pagina-003-1.jpg`. No son capturas de las páginas; para
eso está «PDF a imagen».

- Las fotos en JPEG se copian byte a byte, sin recomprimir. Los JPEG 2000
  también (sin probar con archivos reales).
- Las demás se guardan en PNG, sin pérdida y con su transparencia, también
  los escaneos en blanco y negro (CCITT). Las CMYK de imprenta, incluidas las
  JPEG, pasan a RGB, porque PNG no admite CMYK.
- Una imagen que se repite en varias páginas, como el logotipo de la cabecera,
  sale una sola vez.
- Por defecto se saltan las de menos de 100 píxeles de lado (iconos y
  viñetas); se puede desmarcar.
- También encuentra las imágenes que van dentro de grupos (Form XObject), por
  ejemplo en páginas que vienen de otro PDF.

### Office a PDF

Con LibreOffice sin ventanas. Admite `.docx`, `.xlsx`, `.pptx`, sus versiones
antiguas, OpenDocument, RTF y CSV, varios a la vez. Cada tanda usa un perfil
de LibreOffice temporal, así que no interfiere si lo tienes abierto. Antes de
convertir se miran los primeros bytes del archivo, porque LibreOffice
«convierte» como texto cualquier cosa y además su código de salida no indica
si ha fallado.

### HTML a PDF

![HTML a PDF tras convertir una página ficticia](docs/capturas/html.jpg)

Convierte una dirección web o un archivo `.html` del Mac. Usa WebKit, el
motor de Safari, así que no hay que instalar nada. La página se imprime por
páginas, como «Exportar como PDF» de Safari: el texto se puede seleccionar y
los enlaces siguen funcionando.

Se elige papel (A4 o Carta), orientación, márgenes y si se incluyen los
colores e imágenes de fondo, que al imprimir se suelen quitar. Una web se
guarda en Descargas con el título de la página como nombre; un archivo, junto
al original.

La página se carga sin cookies ni sesión, y hay 45 segundos de límite. Las
webs que piden iniciar sesión salen como las ve alguien sin cuenta, y algunas
cambian de aspecto al imprimir (menús que desaparecen, avisos de cookies).

### PDF a Markdown

![PDF a Markdown con la lista de archivos y la vista previa](docs/capturas/markdown.jpg)

Convierte uno o varios PDF en archivos `.md` junto a cada original y enseña el
resultado en una vista previa con un botón «Copiar» (⇧⌘C), pensado para
pegarlo en un LLM. Combina dos fuentes:

- **Vision** (`RecognizeDocumentsRequest`) divide cada página en párrafos,
  listas y tablas con sus celdas.
- **El texto del propio PDF**, cuando lo tiene, da el texto exacto de cada
  bloque, el tamaño de letra, la negrita y los enlaces. En un escaneo se usa
  el texto que reconoce Vision.

Con eso:

- Los encabezados salen del tamaño de letra: el más grande es `#`, el
  siguiente `##` y el siguiente `###`. Un párrafo corto entero en negrita
  también cuenta como encabezado.
- Las tablas pasan a tablas Markdown con la primera fila como cabecera, y las
  listas a `-` o `1.`.
- Los enlaces ocultos tras un texto pasan a `[texto](url)`. Las direcciones
  escritas a la vista se dejan tal cual, porque los visores de Markdown ya
  las enlazan.
- Las líneas de cada párrafo se unen y las palabras partidas con guion al
  final de línea se recomponen.
- Se quitan los encabezados y pies que se repiten en al menos la mitad de las
  páginas, como «Página 3 de 12». Se puede desactivar.
- Las páginas con el texto tumbado o boca abajo se enderezan antes de leerlas.

No incluye imágenes. Va a unos 0,4 s por página, aunque a veces, al empezar,
el sistema tarda casi un minuto en preparar el análisis.

### Extraer tablas

Busca las tablas de todo el PDF y las pasa a Excel (`.xlsx`) o a CSV. A la
izquierda está la lista, con una casilla para elegir cuáles se guardan. A la
derecha, la página con la tabla marcada y sus celdas, que se pueden corregir
antes de guardar.

![Extraer tablas con un inventario ficticio escaneado y las celdas dudosas en naranja](docs/capturas/tablas.jpg)

- **Tablas partidas.** Si una tabla sigue en la página siguiente con las mismas
  columnas, las dos partes se unen y se quita la cabecera repetida. Se puede
  desactivar.
- **Números y fechas.** `1.234,56`, `12 %` o `35 €` se guardan como números, con
  el mismo aspecto. Los teléfonos, los números muy largos y los códigos con
  ceros delante (`00123`) se quedan como texto. Una fecha clara
  (`24/12/2026`) se convierte. En las que podrían leerse de dos formas
  (`03/04/2026`) decide el resto de la columna; si no lo aclara, siguen como
  texto y se avisa.
- **Cifras dudosas.** `1.234` puede ser mil doscientos treinta y cuatro o uno
  con tres decimales. Se decide con el resto de la columna. Si nada lo aclara,
  se avisa de cómo se va a guardar y se puede cambiar en «Decimales».
- **Escaneos.** El texto se reconoce con Vision. Las celdas que se quedaron en
  blanco pero tienen tinta se leen otra vez ampliadas y salen en naranja, para
  revisarlas. Hay que repasar las cifras de todas formas.
- **Páginas tumbadas.** Se enderezan solas para leerlas y para enseñarlas. El
  PDF original no cambia.

El Excel puede llevar una hoja por tabla o todas en una, con la cabecera en
negrita y fija al bajar cuando hay una hoja por tabla. Se guarda como
`informe-tablas.xlsx` junto al original, y antes se vuelve a leer y se compara
celda a celda. Lo que empieza por `=` se guarda como texto, no como fórmula.

El CSV es un archivo por tabla (`informe-tabla-1.csv`), pensado para un Excel en
español: punto y coma entre celdas, coma en los decimales y UTF-8. Un texto que
Excel tomaría por una fórmula lleva un apóstrofo delante. Al abrir un CSV, Excel
quita los ceros de códigos como `00123`: para conservarlos, mejor el `.xlsx`.

### PDF a Word

Pasa uno o varios PDF a documentos `.docx` pensados para editarlos: el texto va
seguido y con estilos, en lugar de en cajas sueltas que imitan la página. El
original no cambia y el documento se ve en la propia ventana al terminar.

![PDF a Word con un informe ficticio y el documento terminado a la derecha](docs/capturas/word.jpg)

- **Texto.** Los títulos usan los estilos de Word, así que funcionan el índice y
  el panel de navegación. Los párrafos se recomponen enteros, sin un salto en
  cada línea, con su negrita, cursiva, enlaces y tamaño de letra. La letra es
  Times New Roman o Arial, según la del PDF.
- **Listas y tablas.** Son listas y tablas de Word, con su numeración, sus celdas
  combinadas y su alineación. Las tablas partidas entre páginas se unen y la
  cabecera se repite sola en cada hoja.
- **Imágenes.** Cada una va en su sitio entre los párrafos. Los JPEG se copian sin
  recomprimir. Los gráficos hechos con líneas se copian como imagen, con los
  rótulos de los ejes; si llevan párrafos dentro, se deja el texto y se avisa de
  que falta el dibujo.
- **Páginas.** Cada página conserva el tamaño y la orientación del papel. El texto
  va seguido, o cada página del PDF empieza en una hoja nueva si se marca esa
  opción. Los encabezados, pies y logotipos repetidos se quitan, y se puede
  desactivar.
- **Escaneos.** El texto se reconoce con Vision y se avisa: hay que repasarlo,
  sobre todo las cifras.

Dos columnas pasan a una. El documento se vuelve a leer antes de darlo por
guardado y se comparan el texto, las tablas y las imágenes.

### Traducir PDF

Traduce el texto de un PDF con el traductor de Apple, que trabaja en el propio Mac:
el contenido no se envía a ningún sitio. Se guarda una copia (`informe-es.pdf`) con
los fondos, las líneas y las imágenes del original y cada texto en su lugar.

- **Idiomas.** El de origen se reconoce solo y se puede cambiar. Están los que trae
  macOS; no hay catalán, gallego ni euskera.
- **Modos.** «Rápido» y «Fiel». Cada uno usa sus propios idiomas: si no están
  descargados, macOS pregunta antes de bajarlos. La app elige de entrada uno que ya
  esté instalado.
- **Revisar.** Se ven el original y la traducción a la vez. Un clic en la página lleva
  a su texto, que se puede corregir, deshacer y rehacer. Si se cancela a mitad, se
  conserva lo hecho y se puede seguir.
- **El sitio.** El texto original se quita de la página, sin taparlo. La traducción
  conserva el color, el tamaño, la negrita y la alineación. Si es más larga, la letra
  baja hasta el 60 %; si ni así cabe, se avisa.
- **Lo que no se toca.** Los números sueltos de las tablas, el texto en vertical y las
  páginas escaneadas, tumbadas o con fuentes ilegibles, que se avisan.

### Convertir a PDF/A

PDF/A-2b en cuatro pasos:

1. qpdf añade a las fuentes la tabla que relaciona glifos y letras, si falta.
   Sin ella, los PDF hechos en macOS perdían el texto al convertirse. También
   marca los enlaces como imprimibles, porque si no Ghostscript los quita.
2. Ghostscript convierte sin tocar los colores ni recomprimir las fotos.
3. veraPDF valida el resultado. Si no cumple, se repite pasando los colores a
   RGB; si sigue sin cumplir, no se guarda nada.
4. Se comparan las páginas y el texto con el original, y también los enlaces, las notas,
   los marcadores, los formularios y la firma digital. Se avisa si se ha perdido algo.

### Marca de agua y numeración

Se dibujan en una capa encima de la página, sin tocar el contenido. Van como
contornos de letra, no como texto, así que no aparecen al buscar ni hace falta
incrustar fuentes. Funcionan con páginas giradas y con caja de recorte
desplazada.

- **Marca de agua:** texto en gris, rojo o azul, con opacidad del 10 al 100 %,
  en diagonal u horizontal y en tres tamaños.
- **Numeración:** seis posiciones y cuatro formatos («3», «Página 3», «Página 3
  de 12», «3 / 12»), con primer número y página de inicio a elegir.

### Recortar PDF

![Recortar PDF con un recuadro dibujado sobre la página](docs/capturas/recortar.jpg)

Dos maneras:

- **Con un recuadro:** se dibuja sobre la vista previa y se ajusta arrastrando
  sus bordes, o se escriben los márgenes en milímetros. Se quitan los mismos
  márgenes en todas las páginas elegidas.
- **Quitar márgenes en blanco:** cada página se ajusta a lo que tiene escrito o
  dibujado, con un borde de 0 a 20 mm. Las páginas en blanco se dejan como
  están y el aviso las cuenta.

Se aplica a todas las páginas o solo a las que se escriban («1-3, 5»). Solo
cambia la caja de recorte de cada página: no se redibuja nada, así que el
texto sigue siendo texto y los enlaces funcionan. Las páginas giradas se
recortan según se ven. La copia se guarda con `-recortado` junto al original
y se comprueba al volver a abrirla.

### Cambiar tamaño de página

![Un PDF con seis tamaños de página mezclados, pasado a A4](docs/capturas/tamano.jpg)

Para documentos con tamaños mezclados o que hay que imprimir en otro papel. Al
abrir el PDF se ven los tamaños que tiene, y antes de guardar, cuántas páginas
cambian y cómo queda cada una.

- **Papel:** A4, A5, A3, Carta, Legal, el de la primera página o uno a medida.
- **Orientación:** la de cada página, o todas en vertical o en horizontal.
- **Contenido:** ajustado al papel, reducido solo si no cabe, o a su tamaño. En
  este último caso se avisa de las páginas que se cortarían.
- **Margen** de 0 a 30 mm.

El contenido se centra y nunca se deforma: si la proporción es distinta, queda
blanco a los lados. No se vuelve a dibujar nada, así que el archivo pesa casi
lo mismo y se conservan el texto (también el del OCR), los enlaces, los
marcadores, las notas y los formularios. Las páginas que ya tienen ese tamaño
no se tocan. Si el PDF lleva una firma digital, se avisa de que en la copia
dejará de ser válida.

Se guarda junto al original como `informe-a4.pdf` (o `-tamano` con los papeles
a medida). Antes se comprueba el tamaño de cada página, su texto y el sitio de
las notas, los enlaces y los campos.

### Editar marcadores

![El índice propuesto a partir de los títulos y la página a la que lleva cada marcador](docs/capturas/marcadores.jpg)

Los marcadores son el índice que los lectores muestran en la barra lateral. A
la izquierda está la lista y a la derecha la página: al elegir un marcador se
ve adónde lleva.

- **Proponer con los títulos** busca los títulos del documento, también en
  escaneos, y monta un borrador con sus niveles. Cada marcador lleva a la altura
  de su título. Si ya había marcadores, pregunta si sustituirlos o añadir los
  nuevos al final.
- **A mano:** «+» añade uno que lleva a la página que se está viendo. Se pueden
  renombrar, borrar, mover (con los botones o arrastrando), meter unos dentro de
  otros y llevar a otra página. Al mover o borrar uno va también lo que tiene
  dentro.
- **Deshacer y rehacer** con ⌘Z y ⇧⌘Z.

Los marcadores que no se tocan conservan su color, su estilo y su destino
exacto. Los que abren una web u otro archivo se marcan con un enlace y también
se conservan. Solo se cambia el índice, no las páginas. Si el PDF lleva una
firma digital, se avisa de que en la copia dejará de ser válida.

Se guarda junto al original como `informe-marcadores.pdf`, preparado para
abrirse con el índice a la vista. Antes se comprueban el título, el nivel y la
página de cada marcador, y el texto y el tamaño de todas las páginas.

### Rellenar formularios

![Rellenar formularios con la lista de campos y el siguiente vacío marcado](docs/capturas/rellenar.jpg)

Se escribe directamente en los campos del PDF, como en Vista Previa. Al lado
hay una lista con todos los campos y lo que tiene cada uno; al elegir uno, la
vista salta a él y lo marca en naranja. «Siguiente vacío» lleva al próximo
texto o lista sin rellenar, o al próximo grupo de opciones sin ninguna
elegida. Una casilla sin marcar no cuenta como vacía, porque también es una
respuesta.

La copia se guarda con `-rellenado` junto al original, que no se toca. Lo que
se ha escrito no se guarda tal cual sale de PDFKit:

1. Se abre otra vez el original y se le ponen los textos y las listas. Esos
   los dibuja bien PDFKit, con el borde, varias líneas y la fuente incrustada.
2. Si han cambiado casillas u opciones, las arregla **qpdf**. PDFKit las guarda
   de una forma que Chrome y otros visores enseñan sin marcar, así que qpdf
   pone en cada una el estado con su nombre propio («Si», «tarde») y deja sus
   dos dibujos, marcado y sin marcar.
3. En las páginas giradas, PDFKit escribe los textos tumbados. Se le hace dibujar
   cada campo como si la página estuviera derecha, y **qpdf** lo devuelve a su
   sitio y gira el dibujo. Así sale derecho. Si el impreso se giró entero después de
   hacerlo, sus campos quedan altos y estrechos: ahí el texto sigue el sentido de las
   etiquetas, porque derecho se cortaría.

Con **«Que no se pueda cambiar»** el formulario se aplana: lo escrito pasa a
formar parte de la página, desaparecen los campos y el texto se sigue
pudiendo buscar y copiar. Así solo hace falta qpdf si hay textos en páginas
giradas. La copia se llama `-aplanado`.

Los formularios XFA de Adobe (los de LiveCycle) no se pueden rellenar aquí:
si el PDF solo trae XFA, se avisa. Si trae XFA y también campos normales, se
rellenan los normales y al guardar se quita el XFA, para que ningún visor
enseñe la versión antigua. Los campos de firma digital aparecen en la lista,
pero no se rellenan: para una firma dibujada está «Firmar».

### Crear formularios

![Crear formularios sobre un cuestionario ficticio, con los campos propuestos y una lista elegida](docs/capturas/crear-formulario.jpg)

Convierte un PDF normal en uno que se rellena desde cualquier lector. Hay textos de
una o varias líneas, casillas, grupos de opciones en los que solo se marca una y
listas desplegables. Se dibujan sobre la página, y se mueven y se estiran con el ratón
o con las flechas. Cada campo lleva su nombre y, si quieres, una ayuda, un límite de
caracteres o la marca de obligatorio. Se pueden alinear varios, duplicar uno o
repetirlo en todas las páginas: lo que se escriba en una sale en las demás.

**«Buscar huecos»** propone los campos por ti donde hay líneas o puntos para escribir,
recuadros vacíos y cuadraditos para marcar, y les pone de nombre el texto de al lado.
Es un borrador: hay que revisarlo antes de guardar. El sitio de la firma se lo salta.

La copia termina en `-formulario`. Los campos se añaden al final del archivo, así que
lo demás no cambia, tampoco una firma digital anterior. Aun así, algunos programas
avisarán de que el PDF ha cambiado después de firmarse, y la app lo pregunta antes.

Un formulario hecho aquí se puede volver a abrir para corregirlo. Si ya estaba
relleno, los campos que cambies salen vacíos y los demás conservan lo escrito. Los
campos de otros programas se ven en gris y no se tocan.

### Editar texto

Corrige el texto que ya está escrito en un PDF: una fecha, una errata, el título de una
tabla. Al pasar el ratón se marca cada texto; con un clic se elige y se corrige a la
izquierda, y la página cambia mientras se escribe. También se puede cambiar el tamaño,
el color, la negrita y la cursiva, o borrarlo. Se deshace y se rehace, y la copia se
guarda con `-editado` junto al original.

- **Solo cambia lo corregido.** El texto viejo se quita del archivo, sin taparlo, y el nuevo se
  escribe en su sitio. Antes de guardar, la app compara la página con y sin ese texto: si al
  quitarlo cambia algo de alrededor, lo dice y no guarda nada.
- **La letra** es la del PDF si está instalada en el Mac. Si no, Helvetica o Times, y se avisa.
- **Si no cabe**, se avisa y un botón reduce la letra. Nada se achica sin pedirlo.
- **Lo que no se puede editar**: escaneos, texto tumbado y fuentes que no dicen qué letras
  son. La página dice por qué.

Para quitar datos personales es mejor «Censurar PDF», que además busca en todo el
documento.

### Añadir texto

![Añadir texto con un impreso ficticio sin campos, relleno a mano, con una marca, un recuadro y una flecha](docs/capturas/anadir.jpg)

Es para los impresos que no traen campos (los que se imprimen para rellenar
a boli) y para cualquier PDF en el que haga falta escribir algo. La página se
ve en grande y a la izquierda se elige qué poner:

- **Texto**: un clic donde se quiere escribir y se escribe ahí mismo. Return
  hace otra línea; Esc o un clic fuera lo termina. Se elige tamaño, color
  (negro, azul o rojo) y negrita.
- **Marca ✓ y marca ✗**, para las casillas dibujadas.
- **Imagen** (PNG o JPG), por ejemplo un sello. No se deforma al cambiar el
  tamaño y las fotos giradas del móvil se ponen derechas.
- **Recuadro, línea y flecha**, con tres grosores.
- **Tapar en blanco**, un rectángulo blanco encima.

Con «Elegir y mover» se arrastra lo que ya está puesto, se cambia el tamaño
desde las esquinas (en los textos, el ancho, y el texto se reparte en
líneas), y un segundo clic en un texto lo vuelve a editar. Las flechas del
teclado lo mueven de punto en punto (con mayúsculas, de diez en diez), la
tecla de borrar lo quita, ⌘Z deshace y ⇧⌘Z rehace (mientras se escribe un texto,
⌘Z no hace nada; al terminarlo, quita el texto entero). Abajo hay una lista con todo lo
añadido; al elegir algo de la lista, salta a su página.

La copia se guarda con `-editado` junto al original. El texto se escribe con
Helvetica incrustada, así que se puede buscar y copiar. En las páginas
giradas todo queda donde se ve en pantalla.

«Tapar en blanco» solo tapa: lo de debajo sigue en el archivo y se puede
copiar o recuperar. Para quitar un dato de verdad está «Censurar PDF», y la
app lo recuerda al guardar.

### Comparar PDF

![Comparar PDF con dos versiones de un contrato ficticio lado a lado](docs/capturas/comparar.jpg)

Se eligen dos PDF, el original y la versión nueva, y se compara su texto
palabra a palabra. Las páginas sin texto (escaneos) se leen con Vision.

- A la izquierda, la lista de cambios: cambiado, añadido o quitado, con la
  página y el texto de antes y de después.
- A la derecha, las dos versiones lado a lado: en rojo lo quitado del original
  y en verde lo añadido en la nueva. Al elegir un cambio, las dos saltan a él.
- «Guardar informe…» crea un PDF con la lista y las dos versiones marcadas,
  con el número de cada cambio en el margen y un índice para ir a cada parte.

Las comillas y guiones tipográficos («», “”, –) cuentan igual que los rectos,
y un cambio de saltos de línea no es un cambio. Cuando un trozo quitado o
añadido podría empezar en varios sitios, se coloca para que empiece y acabe
en final de frase.

### Subrayar y comentar

![Subrayar y comentar con varias marcas en un documento ficticio y la lista a la derecha](docs/capturas/comentar.jpg)

Marcas de verdad, de las que lleva el propio PDF: se pueden cambiar o borrar
después, aquí o en cualquier otro programa que las admita.

- **Marcar texto.** Selecciona y pulsa Resaltar, Subrayar o Tachar. Si pulsas antes
  de seleccionar, la herramienta se queda activa para marcar varios trozos seguidos;
  Escape la suelta.
- **Notas.** Pulsa Nota y luego el sitio de la página. A lo que ya está marcado
  también se le puede poner un comentario.
- **Colores.** Cinco. Con una marca elegida, cambian el suyo.
- **La lista** de la derecha tiene todas las marcas por páginas, con su texto y su
  comentario. Al elegir una, la página va hasta ella. Suprimir la borra.
- **Marcas que ya traía el PDF.** Salen en la lista y se pueden cambiar o borrar.
  Las de otras clases (dibujos, sellos, texto libre) solo se pueden borrar. Si
  borras una marca con respuestas, se van también, para que lo escrito no se quede
  dentro del archivo.
- **Autor.** Solo se guarda si lo escribes.
- **Exportar** guarda la lista en Markdown o en CSV para Excel.

Un escaneo no tiene texto que marcar: la app lo avisa y propone pasarlo antes por
«Reconocer texto (OCR)». Las notas sí se pueden poner. Si el dueño del PDF no deja
añadir comentarios, lo dice al abrirlo. Si el PDF tenía una firma digital, avisa de
que en la copia deja de valer.

### Proteger con contraseña

Una sola herramienta que pone o quita la protección según el PDF. Cifra con
AES-256 mediante qpdf (PDFKit solo ofrece RC4 de 128 bits, ya obsoleto).
Permite impedir imprimir, copiar o modificar, con una segunda contraseña para
quitar esos límites. Al proteger solo se admiten caracteres ASCII, porque
Vista Previa no abre PDF cuya contraseña lleve tildes o eñes.

### Firmar

Dibujas la firma una vez con el ratón o el trackpad y se guarda como trazos
vectoriales. Luego eliges página, tamaño y color (negro o azul) y la arrastras
sobre la vista previa. Es una imagen de tu firma, **no una firma digital con
certificado** (para eso está la herramienta siguiente): no sirve donde se exija
firma electrónica, y si el PDF ya tenía una firma digital, la pierde.

### Firmar con certificado

![Firmar con certificado un PDF ficticio que ya tenía otra firma](docs/capturas/certificado.jpg)

Firma digital con un certificado que ya esté en el Llavero, como el de la FNMT. La
app enseña los que hay, con su emisor y su caducidad, y aparta los que no sirven
diciendo por qué. La clave no sale del Llavero: es macOS quien firma y quien pide
permiso para usarla.

La firma puede ser invisible o llevar un recuadro con el nombre, la fecha y, si
quieres, el motivo, el lugar y tu firma dibujada. **El DNI no se escribe en la
página, pero suele ir dentro del certificado**, y quien reciba el PDF puede verlo
en los detalles de la firma. La app lo avisa antes de firmar.

El formato es PAdES básico (B-B), el europeo para firmar PDF. Se añade al final del archivo sin
tocar lo anterior, así que un PDF puede llevar varias firmas y todas siguen
valiendo.

Al abrir un PDF ya firmado se ve quién lo firmó, cuándo dice que lo hizo, si ha
cambiado después y si macOS reconoce a quien emitió el certificado. No se consulta
internet: no hay sello de tiempo oficial ni se sabe si un certificado está anulado.

### Censurar PDF

![Censurar PDF con las marcas sobre un informe ficticio](docs/capturas/censurar.jpg)

Tapa con negro lo que no debe verse y lo borra de verdad: el texto de debajo
no se puede copiar, buscar ni recuperar del archivo. Hay tres formas de marcar,
y se pueden combinar:

- **Buscar un texto.** Marca todas las veces que aparece, como palabra
  completa y sin distinguir mayúsculas ni tildes («lucia» encuentra «Lucía»).
- **Detectar datos.** Correos, DNI y NIE, teléfonos, fechas y números de seis
  o más cifras (historia clínica, NUSS…). Cada uno se puede desmarcar.
- **A mano.** Arrastrando sobre la página. Sirve para firmas, fotos o
  cualquier zona.

Las marcas se revisan página a página, con miniaturas que dicen cuántas hay en
cada una. Pulsar una marca la deja sin tapar sin borrarla. En las páginas
escaneadas, la búsqueda y la detección funcionan reconociendo el texto con
Vision.

Al guardar:

- Cada página con marcas pasa a ser una imagen a 200 ppp con los rectángulos
  ya pintados, y encima se pone, invisible, el texto que no estaba tapado. Así
  se sigue pudiendo buscar y copiar.
- Las páginas sin marcas pasan tal cual.
- La copia se monta en un documento nuevo, así que no lleva adjuntos,
  formularios, metadatos XMP ni la estructura de accesibilidad del original.
- Se quitan las notas, campos y enlaces de cualquier página que repitan algo
  de lo tapado.
- El título, el autor y los marcadores se quitan si está marcada la casilla.
  Si no, se conservan, salvo los que contengan algo de lo tapado.
- Antes de dar la copia por buena, se vuelve a abrir y se comprueba que no hay
  texto bajo los rectángulos, que estos salen negros y que lo buscado o
  detectado no aparece en ningún sitio. Si algo falla, no se guarda.

Se guarda junto al original como `informe-censurado.pdf`.

### Limpiar datos ocultos

![Limpiar datos ocultos con lo que lleva un informe ficticio](docs/capturas/limpiar.jpg)

Al abrir el PDF enseña lo que lleva dentro y no se ve en las páginas:

- La información del documento: título, autor, asunto, palabras clave, el
  programa con que se hizo y las fechas.
- La descripción XMP, con el autor y el programa si los tiene.
- Comentarios, contados por página y por clase (notas, resaltados, sellos,
  dibujos a mano…). Los enlaces y los campos del formulario no cuentan.
- Archivos adjuntos, con su nombre: los del documento, los pegados en una
  página y los asociados (`/AF`, como en las facturas electrónicas).
- JavaScript y acciones automáticas (al abrir, al cerrar, al pasar por una
  página) y las que abren otro programa.
- Datos privados que guarda el programa que lo hizo (`PieceInfo`) y las
  miniaturas de las páginas.
- Los marcadores, que suelen servir para algo y por eso salen sin marcar.
- Versiones anteriores: un PDF guardado encima de sí mismo conserva lo que
  tenía antes, a veces con texto que luego se borró.

Cada cosa tiene su interruptor. La copia la escribe qpdf entera de nuevo, así
que las versiones anteriores se van siempre. Lo que se quita deja de estar en
el archivo, también si otro objeto lo seguía nombrando (la estructura de
accesibilidad nombra los comentarios, por ejemplo). Después se vuelve a leer
la copia y se miran todos sus objetos: si queda algo de lo marcado o alguna
versión anterior, no se guarda. El mensaje final dice lo que se ha quitado.

El texto y las imágenes de las páginas no cambian, y los enlaces y los campos
del formulario se quedan con lo que tengan escrito. Los comentarios sí se ven
(un resaltado, un sello, una firma dibujada en Vista Previa), así que al
quitarlos desaparecen de la página. Un PDF que se abre sin contraseña pero
tiene límites de impresión o copia los conserva en la copia limpia. Para fijar los campos está «Rellenar
formularios» con «Que no se pueda cambiar», y para tapar un dato del texto,
«Censurar PDF». Si el PDF tiene capas ocultas, se avisa, porque pueden
esconder contenido dentro de las páginas.

Se guarda junto al original como `informe-limpio.pdf`.

## Arquitectura

App de una sola ventana en SwiftUI con Swift 6 (concurrencia estricta). La
lógica de cada herramienta está separada de su vista, para poder probarla sin
interfaz. Las palabras propias del proyecto están en [CONTEXT.md](CONTEXT.md).

```
pdf-mac/
├── project.yml                 Definición del proyecto para XcodeGen
├── CONTEXT.md                  Glosario
├── PDFMac/
│   ├── PDFMacApp.swift         Punto de entrada
│   ├── VistaPrincipal.swift    Barra lateral, buscador y rejilla de herramientas
│   ├── Herramienta.swift       Lista de herramientas y sus categorías
│   ├── Comun.swift             Diálogos, zona para soltar archivos, avisos, botón principal
│   ├── SesionEdicion.swift     Deshacer, rehacer y avisar de cambios sin guardar
│   ├── ControlSalida.swift     Preguntar al volver atrás, cerrar la ventana y salir
│   ├── OperacionesPDF.swift    Unir, dividir y aplicar un plan de páginas
│   ├── InsertarPaginas.swift   Insertar e intercalar páginas con qpdf
│   ├── Hojas.swift             Varias páginas por hoja y folleto
│   ├── Rangos.swift            Interpreta rangos como «1-3, 5, 8-»
│   ├── ProgramaExterno.swift   Lanza procesos externos con cancelación
│   ├── MotorGhostscript.swift  Localiza y ejecuta Ghostscript
│   ├── Compresor.swift         Perfiles de compresión y comprobaciones
│   ├── AjustesPersonalizados.swift  Perfil Personalizado
│   ├── Analizador.swift        Recorre el PDF y describe imágenes y fuentes
│   ├── Reconocedor.swift       OCR con Vision
│   ├── Lotes.swift             Varias tareas seguidas a muchos PDF
│   ├── Perdidas.swift          Compara una copia con su original y avisa
│   ├── CapaPagina.swift        Capa que se dibuja encima de cada página
│   ├── Sellos.swift            Marca de agua y numeración
│   ├── Recorte.swift           Recortar con la caja de recorte
│   ├── TamanoPagina.swift      Cambiar el papel y la escala de cada página
│   ├── Marcadores.swift        Leer, proponer, editar y guardar el índice
│   ├── Formularios.swift       Leer y guardar formularios (PDFKit y qpdf)
│   ├── CreadorFormularios.swift  Escribir y volver a leer los campos de un formulario
│   ├── EdicionCampos.swift     Alinear, duplicar y repetir campos
│   ├── BuscadorHuecos.swift    Encontrar los sitios para escribir en un impreso
│   ├── Anadidos.swift          Textos, marcas, imágenes y flechas sobre la página
│   ├── Comparador.swift        Comparar el texto e informe de cambios
│   ├── Anotaciones.swift       Marcas y notas: leer, poner, quitar y listar
│   ├── Conversiones.swift      PDF a imagen e imagen a PDF
│   ├── ExtractorImagenes.swift Sacar las imágenes que lleva el PDF
│   ├── ConversorOffice.swift   Office a PDF con LibreOffice
│   ├── ConversorMarkdown.swift PDF a Markdown con Vision y el texto del PDF
│   ├── RescateCeldas.swift     Releer las celdas que Vision deja en blanco
│   ├── ExtractorTablas.swift   Encontrar y unir tablas; números y fechas
│   ├── LibroExcel.swift        Escribir y volver a leer archivos .xlsx
│   ├── GuardarTablas.swift     Guardar las tablas en Excel o CSV
│   ├── ConversorWord.swift     Montar el documento de Word
│   ├── DocumentoWord.swift     Escribir y volver a leer archivos .docx
│   ├── QuitarTexto.swift       Quitar el texto de una página sin tocar lo demás
│   ├── Bloques.swift           Repartir el texto en bloques y volver a escribirlo
│   ├── EdicionTexto.swift      Cambiar unos textos de la página y dejar el resto igual
│   ├── Traduccion.swift        Qué se puede traducir de un PDF y en qué idioma está
│   ├── Traductor.swift         Idiomas y traductor de Apple
│   ├── LectorDibujos.swift     Sitio de imágenes, gráficos y fuentes en la página
│   ├── Censura.swift           Censurar: buscar, detectar, tapar y comprobar
│   ├── Limpieza.swift          Leer y quitar los datos ocultos con qpdf
│   ├── ConversorHTML.swift     HTML a PDF con WebKit
│   ├── Reparador.swift         Reparar con qpdf y Ghostscript
│   ├── MejoraEscaneos.swift    Qué páginas son escaneos, y guardar la copia mejorada
│   ├── LimpiezaEscaneo.swift   Medir la inclinación, el borde y el papel de una imagen
│   ├── ConversorPDFA.swift     PDF/A con qpdf, Ghostscript y veraPDF
│   ├── Contrasenas.swift       Proteger y quitar contraseñas con qpdf
│   ├── Firma.swift             Firma dibujada: trazos, colocación y guardado
│   ├── Certificados.swift      Leer certificados del Llavero y firmar con ellos
│   ├── ActualizacionPDF.swift  Añadir objetos a un PDF sin tocar lo que había
│   ├── FirmaDigital.swift      Firma con certificado y su recuadro
│   ├── ComprobarFirmas.swift   Comprobar las firmas que ya trae un PDF
│   ├── IconoApp.icon           Icono por capas (se edita con Icon Composer)
│   └── Herramientas/           Una vista por herramienta
├── PDFMacTests/                Pruebas con Swift Testing
├── scripts/
│   ├── generar-corpus.swift    Crea los PDF de prueba
│   └── linea-base.sh           Mide la compresión con los ajustes de Ghostscript
├── pruebas/corpus/propios/     Tus PDF reales para probar (no se suben a git)
└── docs/
    ├── DIARIO.md               Diario de desarrollo
    └── capturas/               Imágenes del README
```

### Añadir una herramienta o una categoría

1. Añade un caso a `Herramienta` en `PDFMac/Herramienta.swift`, con su nombre,
   descripción, símbolo SF Symbols y categoría. La categoría es obligatoria:
   sin ella no compila. Si no encaja en ninguna, crea una nueva.
2. Crea su vista en `PDFMac/Herramientas/` y enlázala en `VistaPrincipal`. El
   botón va con `.accionPrincipal`, y el progreso y el resultado, en `BarraEstado`.
3. Para una categoría nueva, basta un caso más en `Categoria`, con su símbolo: la
   barra lateral se actualiza sola.
4. Ejecuta `xcodegen generate` para que Xcode vea los archivos nuevos.

## Pruebas

404 pruebas en 48 grupos, con Swift Testing. Antes de la primera vez hay que
generar el corpus de prueba (ver más abajo), porque alguna prueba lo usa:

```bash
swift scripts/generar-corpus.swift
xcodebuild test -project PDFMac.xcodeproj -scheme PDFMac -destination 'platform=macOS,arch=arm64' -derivedDataPath build
```

Tardan algo más de un minuto. Necesitan los cuatro programas externos
instalados: si falta alguno, sus pruebas fallan con un mensaje que dice cómo
instalarlo.

Cubren, entre otras cosas: rangos mal escritos, que comprimir conserve páginas,
título y marcadores, que la marca de agua, el número y la firma caigan en su
sitio con giros de 0, 90, 180 y 270 grados, que el OCR no altere la imagen, el
cifrado AES-256 y sus límites, la validación PDF/A con veraPDF y la detección
de archivos de Office falsos o con contraseña.

### Corpus de prueba

`scripts/generar-corpus.swift` crea siete PDF sintéticos, siempre iguales,
en `pruebas/corpus/generados/`:

```bash
swift scripts/generar-corpus.swift
```

| Archivo | Qué simula |
|---|---|
| `01-texto.pdf` | Solo texto vectorial, 12 páginas |
| `02-fotos-movil.pdf` | 6 fotos de 12 MP en JPEG |
| `03-escaneado-gris.pdf` | Escaneo en gris a 300 ppp con papel no blanco y motas |
| `04-mixto.pdf` | Texto, gráfico vectorial e imágenes RGB sin comprimir |
| `05-cmyk-imprenta.pdf` | Imágenes y colores CMYK, como un PDF de imprenta |
| `06-danado.pdf` | El mixto cortado al 60 % |
| `07-escaneado-torcido.pdf` | Escaneo en color torcido, con borde negro y sombra; una página vacía y otra solo con lápiz |

Para probar con PDF reales, ponlos en `pruebas/corpus/propios/`: esa carpeta
está en `.gitignore` y nunca se sube. Aun así, mejor sin datos personales.

```bash
scripts/linea-base.sh pruebas/corpus/propios
```

## Versiones

La versión está en `project.yml` (`MARKETING_VERSION`) y se ve al pie
de la barra lateral.

- **0.1.0** (9-dic-2026): las catorce herramientas y la barra de categorías.
- **0.1.1** (12-dic-2026): PDF a Markdown.
- **0.1.2** (12-dic-2026): Censurar PDF y la categoría «Seguridad PDF».
- **0.1.3** (12-dic-2026): categoría «Editar PDF» con Marca de agua y Numerar páginas; ya no hay herramientas sin categoría.
- **0.1.4** (13-dic-2026): Reparar PDF, en «Optimizar PDF».
- **0.1.5** (13-dic-2026): HTML a PDF, en «Convertir PDF».
- **0.1.6** (13-dic-2026): Recortar PDF, en «Editar PDF».
- **0.1.7** (13-dic-2026): categoría «Revisar PDF» con Comparar PDF.
- **0.1.8** (13-dic-2026): Extraer imágenes, en «Convertir PDF».
- **0.1.9** (20-dic-2026): Rellenar formularios, en «Editar PDF».
- **0.1.10** (20-dic-2026): Añadir texto, en «Editar PDF».
- **0.1.11** (20-dic-2026): Limpiar datos ocultos, en «Seguridad PDF».
- **0.1.12** (23-dic-2026): Varias páginas por hoja, en «Ordenar PDF». Al
  cancelar, un programa externo que no responde se corta a la fuerza.
- **0.1.13** (23-dic-2026): Cambiar tamaño de página, en «Editar PDF».
- **0.1.14** (24-dic-2026): Editar marcadores, en «Editar PDF».
- **0.1.16** (24-dic-2026): PDF a Word, en «Convertir PDF». «PDF a Markdown»
  reconoce la negrita y la cursiva aunque la fuente del PDF no esté instalada en
  el Mac.
- **0.1.15** (24-dic-2026): Extraer tablas, en «Convertir PDF». «PDF a Markdown»
  recupera cifras sueltas que antes perdía en las tablas escaneadas y endereza
  las páginas tumbadas.
- **0.1.17** (24-dic-2026): diseño nuevo según las guías de Apple para macOS 27:
  barra lateral, buscador, botón principal arriba e icono por capas.
- **0.1.18** (24-dic-2026): Procesar varios PDF, en «Optimizar PDF». «Convertir a
  PDF/A» conserva los enlaces, que antes se perdían en muchos documentos.
- **0.1.19** (24-dic-2026): «Comprimir» y «Convertir a PDF/A» avisan si la copia pierde
  algo, por ejemplo los campos de un formulario. Icono nuevo.
- **0.1.20** (24-dic-2026): Subrayar y comentar, en «Revisar PDF».
- **0.1.21** (24-dic-2026): Firmar con certificado, en «Seguridad PDF».
- **0.1.22** (25-dic-2026): Crear formularios, en «Editar PDF». «Rellenar formularios»
  corrige un defecto de estructura en las copias donde solo se escriben textos.
- **0.1.23** (25-dic-2026): «Rellenar formularios» escribe derechos los textos y las
  listas de las páginas giradas, en la copia editable y en la aplanada.
- **0.1.24** (31-dic-2026): ocho herramientas preguntan antes de abrir otro PDF si hay
  cambios sin guardar. Rehacer en «Añadir texto» y «Crear formularios»; deshacer y rehacer
  en «Censurar», «Organizar» y «Rotar».
- **0.1.25** (31-dic-2026): esas ocho herramientas preguntan también al volver atrás, al cerrar
  la ventana y al salir de la app, y esperan si se está guardando.
- **0.1.26** (31-dic-2026): Traducir PDF, en «Convertir PDF».
- **0.1.27** (31-dic-2026): Editar texto, en «Editar PDF». Arregla un fallo por el que algunos
  PDF no se podían traducir y que podía afectar también a «Cambiar tamaño de página» y a PDF/A.
- **0.1.28** (1-ene-2027): Mejorar escaneos, en «Optimizar PDF».
- **0.1.29** (1-ene-2027): Insertar páginas, en «Ordenar PDF».
- Cada cambio posterior en la app sube el último número (0.1.1, 0.1.2…) y el
  número de compilación (`CURRENT_PROJECT_VERSION`).
- El salto a 0.2.0 se decidirá más adelante.

## Limitaciones conocidas

- **Apagar o reiniciar el Mac con cambios sin guardar** detiene el apagado: la app pregunta y,
  después de contestar, hay que volver a pedirlo.
- **Solo Apple Silicon y macOS 27.** No hay versión para Intel ni para
  sistemas anteriores.
- **Sin firma de desarrollador.** Al pasar la app a otro Mac, Gatekeeper la
  bloqueará la primera vez; hay que permitirla en Ajustes del Sistema →
  Privacidad y seguridad → «Abrir igualmente».
- **Office a PDF** solo se ha probado con archivos creados por LibreOffice: la
  fidelidad con documentos hechos en Microsoft Office está sin comprobar. Las
  fuentes que no estén en el Mac se sustituyen y el texto puede moverse.
- **PDF a Markdown** omite las imágenes y deja las listas anidadas en un solo
  nivel. En los escaneos, los títulos son aproximados y Vision puede perder
  textos muy cortos dentro de una tabla, como «T1» pegado al borde de una celda.
- **Traducir PDF** usa Helvetica o Times en lugar de la letra original. No traduce
  escaneos, texto dentro de imágenes, comentarios, campos de formulario ni marcadores.
  Los subrayados dibujados aparte se quedan con el largo de antes. En las tablas sin
  líneas el reparto es aproximado, y los números sueltos conservan su formato
  («1,250.50»). La traducción puede tener errores: hay que revisarla. La descarga de
  idiomas y el modo «Rápido» están sin probar.
- **PDF a Word** no se ha probado con Microsoft Word, que no está instalado aquí:
  se ha comprobado con los esquemas del formato, LibreOffice y Vista Rápida.
  TextEdit lo abre, pero enseña los títulos sin formato, las listas numeradas con
  puntos y ninguna imagen: para editarlo, mejor Word o LibreOffice. No
  copia colores, fondos, recuadros ni notas flotantes. El texto de las figuras
  copiadas como imagen no se puede editar. En los escaneos no se separan las
  fotos ni se sabe qué iba en negrita. Las tablas dependen de lo mismo que
  «Extraer tablas».
- **Extraer tablas** depende de que Vision reconozca la tabla. Las que tienen
  líneas salen bien. Las que solo tienen líneas entre filas o una cabecera
  subrayada suelen salir, pero dos seguidas pueden acabar juntas. Las que no
  tienen ninguna línea a menudo no se encuentran. El texto de una celda
  combinada va a la primera casilla y el resto queda vacío. En un escaneo puede
  haber letras o cifras mal leídas sin marcar. El resultado se ha abierto con
  LibreOffice, openpyxl y la Vista rápida, pero no con Microsoft Excel.
- **Censurar PDF** solo busca en el texto de la página. Un nombre dentro de una
  foto o un dibujo de una página que sí tiene texto no se encuentra: hay que
  taparlo a mano. En los escaneos, Vision puede leer mal un dato (en la prueba,
  la «Z» de un DNI salió como «2») y entonces la detección no lo ve. Las
  páginas censuradas pesan más (unos 150 KB cada una) y pierden la nitidez del
  texto vectorial.
- **Limpiar datos ocultos** no entra en las páginas ni en las imágenes: los
  datos EXIF dentro de una foto JPG (cámara, fecha, a veces el lugar), el
  contenido de las capas ocultas y lo que haya fuera del recorte se quedan.
  Tampoco quita la estructura de accesibilidad ni los nombres de las fuentes.
  Un PDF con firma digital pierde la validez de la firma al limpiarlo, y los
  datos de quien firmó siguen dentro.
- **Comprimir y PDF/A aplanan los formularios.** Ghostscript deja a la vista lo que
  hay escrito, pero en la copia ya no se puede rellenar. La app avisa después
  de guardar; para seguir rellenándolo hay que usar el original.
- **Procesar varios PDF** va de uno en uno y no recuerda la lista: al volver a la
  pantalla principal se cancela lo que quede. No admite contraseñas ni el perfil
  Personalizado. La tanda más larga probada es de 50 PDF pequeños.
- **Insertar páginas** no trae los marcadores del PDF insertado, y un enlace a una página que no
  se inserta deja de funcionar. Las páginas insertadas pierden las etiquetas de accesibilidad.
  Una firma digital deja de valer, los límites del PDF insertado no pasan a la copia y sus capas
  ocultas pueden quedar a la vista; la app avisa de las tres cosas. No admite PDF con contraseña
  de abrir ni imágenes sueltas.
- **Firmar con certificado** se ha probado con certificados inventados, y dan sus
  firmas por buenas OpenSSL y Poppler. Falta probarlo con un certificado real y
  pasar el resultado por AutoFirma o VALIDe. El DNI electrónico solo funcionará si
  macOS lo enseña como un certificado más; no se ha podido probar. No firma PDF
  protegidos ni dañados. En páginas recortadas cuyo recorte no empieza en la
  esquina, PDFKit no enseña los recuadros de firma, los haga quien los haga, así que
  puede pasar en Vista Previa; el Finder y Poppler sí los enseñan, y la firma vale igual.
  La vista previa de la app tampoco enseña los recuadros que ya hubiera en algunas
  páginas giradas.
- **El folleto** no se ha probado en papel: el orden está comprobado en el
  archivo, sin imprimirlo ni doblarlo.
- **Cambiar tamaño tampoco borra** lo que ya estaba recortado ni lo que se
  corta al dejar el contenido a su tamaño: no se ve, pero sigue en el archivo.
- **Editar marcadores propone un borrador.** Encuentra los títulos por su tamaño
  y su aspecto, así que puede saltarse alguno o tomar por título una línea que
  no lo es, sobre todo en escaneos.
- **Recortar oculta, no borra.** Lo que queda fuera del recorte sigue en el
  archivo y se puede recuperar; para quitar datos de verdad está Censurar. La
  herramienta `sips` de macOS dibuja mal los PDF recortados (ignora el
  desplazamiento del recorte), aunque Vista Previa, Quick Look y Ghostscript
  los muestran bien.
- **Extraer imágenes saca lo que hay guardado**, no lo que se ve: una imagen
  troceada en tiras sale en tiras, y una recortada por la página sale entera.
  Las imágenes muy pequeñas escritas dentro del contenido de la página («en
  línea») no se sacan. Las que están en un formato que Quartz no sabe leer se
  cuentan y se avisa.
- **Rellenar formularios necesita qpdf para las casillas y las páginas giradas.** Sin
  qpdf se puede guardar una copia con los textos y las listas, o aplanada, pero no una
  editable con casillas u opciones cambiadas, ni ninguna con textos en páginas giradas.
  En esas páginas el texto se ve tumbado en la app mientras se escribe, porque lo dibuja
  PDFKit, y en Vista Previa puede verse igual al abrir la copia editable. La copia
  guardada lleva el texto derecho. No hace los cálculos ni las
  validaciones que algunos formularios llevan en JavaScript, ni rellena XFA ni
  firmas digitales. Solo se ha probado con formularios hechos a mano y con
  LibreOffice, no con impresos reales de la Administración.
- **Crear formularios** no hace cálculos ni validaciones, ni pone botones de enviar o
  campos de firma. El resultado se ha rellenado con la propia app y con el motor de
  Chrome, y Poppler y Ghostscript lo muestran bien. Falta probarlo en Acrobat, que no
  está instalado aquí. Las letras son las de Europa occidental. «Buscar huecos» no
  propone nada en las celdas vacías de una tabla ni en los escaneos sin texto, y pone
  casillas sueltas aunque la pregunta sea de elegir una: para eso hay que borrarlas y
  poner opciones. En páginas giradas, lo que se escriba con Vista Previa sale tumbado,
  porque PDFKit no hace caso del giro; en Chrome y en la copia que guarda «Rellenar
  formularios» sale derecho. En los
  formularios XFA, los protegidos, los dañados y los certificados no se pueden poner campos.
- **Mejorar escaneos no arregla fotos de móvil.** No corrige la perspectiva, las páginas
  dobles de un libro ni inclinaciones de más de 10°. Un recuadro gris claro puede quedar
  blanco, los colores se aclaran algo y una foto en grises muy clara puede pasar por papel. Una hoja
  llena de negrita muy apretada puede no enderezarse sola. Conviene mirar el «Después». La
  imagen se vuelve a comprimir y la copia puede ocupar más: un escaneo en gris del corpus pasa
  de 2,1 a 3,2 MB. En las pruebas, el texto se reconoce igual de bien antes que después, así
  que no es un paso previo necesario para el OCR.
- **Editar texto cambia cada texto dentro de su sitio.** Lo de debajo no baja si un párrafo
  crece. Los párrafos justificados quedan alineados a la izquierda, y los subrayados y las
  zonas de enlace conservan el tamaño de antes. En una firma digital, la copia deja de ser
  válida, y se avisa. La primera página que se abre en un Mac nuevo puede tardar más de
  20 segundos, mientras macOS prepara el análisis de párrafos.
- **Añadir texto dibuja encima y no se puede editar después.** Lo añadido
  queda como parte de la página: otro programa no lo deja mover ni corregir,
  y en la app tampoco se puede recuperar al volver a abrir la copia (hay que
  hacerlo otra vez desde el original). «Tapar en blanco» no borra lo de
  debajo. Con el impreso de LibreOffice de las pruebas, `qpdf --check` da un
  aviso menor («object has offset 0»). Sale igual con cualquier capa dibujada
  por PDFKit sobre ese archivo, así que probablemente también con Marca de
  agua y Firmar; qpdf y los visores lo leen bien.
  Al abrir y al guardar, PDFKit vuelve a dibujar todos los textos y listas
  que tienen algo escrito, así que pueden cambiar un poco de aspecto (letra,
  margen) respecto al original.
- **Comparar PDF solo mira el texto**: no ve cambios de formato, colores ni
  imágenes. Un párrafo que cambia de sitio sale como quitado en un lado y
  añadido en otro. Con escaneos, un error de lectura de Vision sale como
  cambio; no se ha probado a mano con escaneos reales.
- **Subrayar y comentar** no dibuja a mano ni pone sellos, y no se puede contestar
  a un comentario (las respuestas que ya hubiera se ven). Los subrayados ondulados
  de otros programas salen en la lista y se conservan, pero no se ven en la página,
  porque PDFKit no los dibuja. Al volver atrás no pregunta si quieres guardar.
- **PDFKit guarda en PDF 1.3.** Unir, dividir, OCR, marca de agua, numeración
  y firma producen PDF 1.3. Se abren bien en cualquier lector.
- **Comprimir quita los límites** de impresión y copia de los PDF que solo
  tienen contraseña de propietario.
- Sin comprobar a mano: reordenar arrastrando miniaturas en Organizar y filas
  en Unir, dibujar la firma con el trackpad y escribir contraseñas en la app
  (lo cubren las pruebas automáticas).

## Programas externos y licencias

PDF Mac no incluye ninguno de estos programas: los busca donde los instala
Homebrew y los ejecuta como procesos aparte.

| Programa | Licencia | Web |
|---|---|---|
| Ghostscript | AGPL-3.0 | https://www.ghostscript.com |
| qpdf | Apache 2.0 | https://qpdf.sourceforge.io |
| veraPDF | GPL-3.0 o MPL-2.0 | https://verapdf.org |
| LibreOffice | MPL-2.0 | https://www.libreoffice.org |

Ghostscript es AGPL: si alguna vez se distribuyera la app junto con
Ghostscript, habría que cumplir esa licencia (ofrecer el código fuente
correspondiente). Para uso propio, instalándolo cada uno con Homebrew, no hay
nada que hacer.

## Diario de desarrollo

[docs/DIARIO.md](docs/DIARIO.md) recoge cada fase en el orden en que se hizo:
qué se midió, qué alternativas se descartaron y por qué, y qué se comprobó a
mano en la app. Es la referencia para entender decisiones como por qué
Pantalla no convierte el color si no hay CMYK o por qué las contraseñas no
admiten tildes.

## Licencia

El código de PDF Mac se publica con licencia [MIT](LICENSE).
