# PDF Mac: diario de desarrollo

Notas de cada fase en el orden en que se hicieron: qué se midió, qué se
decidió y qué se comprobó a mano en la app. La descripción general del
proyecto está en el [README](../README.md).

- Requisitos: Mac con Apple Silicon, macOS 27 o superior, Xcode 27.
- Motor de compresión: Ghostscript (`brew install ghostscript`). Licencia AGPL:
  válida para este uso; si se reparte la app, hay que ofrecer también el código.
- Contraseñas: qpdf (`brew install qpdf`), licencia Apache 2.0.
- Validación de PDF/A: veraPDF (`brew install verapdf`, trae Java; unos 410 MB
  entre los dos). Opcional: sin él la app convierte, pero no valida.
- Office a PDF: LibreOffice (`brew install --cask libreoffice`, unos 810 MB),
  licencia MPL 2.0.

## Versiones

La versión se fija en `project.yml` (`MARKETING_VERSION`) y la app la muestra
al pie de la barra lateral («Versión 0.1.29 · en desarrollo»).

- 0.1.0: barra de categorías en la ventana principal.
- 0.1.1: PDF a Markdown.
- 0.1.2: Censurar PDF y la categoría «Seguridad PDF».
- 0.1.3: categoría «Editar PDF»; todas las herramientas tienen categoría.
- 0.1.4: Reparar PDF.
- 0.1.5: HTML a PDF.
- 0.1.6: Recortar PDF.
- 0.1.7: categoría «Revisar PDF» con Comparar PDF.
- 0.1.8: Extraer imágenes.
- 0.1.9: Rellenar formularios.
- 0.1.10: Añadir texto.
- 0.1.11: Limpiar datos ocultos.
- 0.1.12: Varias páginas por hoja.
- 0.1.13: Cambiar tamaño de página.
- 0.1.14: Editar marcadores.
- 0.1.15: Extraer tablas.
- 0.1.16: PDF a Word.
- 0.1.17: diseño nuevo, con barra lateral e icono por capas.
- 0.1.18: Procesar varios PDF.
- 0.1.19: avisos de lo que se pierde en Comprimir y en PDF/A, e icono nuevo.
- 0.1.20: Subrayar y comentar.
- 0.1.21: Firmar con certificado.
- 0.1.22: Crear formularios.
- 0.1.23: Rellenar formularios escribe derecho en páginas giradas.
- 0.1.24: sesión de edición: avisos de cambios sin guardar, deshacer y rehacer.
- 0.1.25: avisos al volver atrás, al cerrar la ventana y al salir de la app.
- 0.1.26: Traducir PDF.
- 0.1.27: Editar texto.
- 0.1.28: Mejorar escaneos.
- 0.1.29: Insertar páginas.
- Cada commit que cambie la app sube el último número (0.1.1, 0.1.2…) y el
  número de compilación (`CURRENT_PROJECT_VERSION`).
- No se pasa a 0.2.0 sin autorización expresa.

## Puesta en marcha

```sh
brew install ghostscript qpdf verapdf xcodegen
brew install --cask libreoffice
xcodegen generate                 # crea PDFMac.xcodeproj a partir de project.yml
open PDFMac.xcodeproj             # o compilar y probar desde terminal:
xcodebuild test -project PDFMac.xcodeproj -scheme PDFMac -destination 'platform=macOS,arch=arm64' -derivedDataPath build
```

El `.xcodeproj` no se guarda en git: si se cambia `project.yml`, se vuelve a generar.

Icono: la imagen original está en `diseno/icono-original.jpg`. La
app usa `PDFMac/IconoApp.icon`, un dibujo nuevo por capas (ver
[Icono nuevo](#icono-nuevo-24-dic-2026-versión-0119)). Se edita con Icon
Composer, que viene con Xcode.

## Estructura

| Ruta | Contenido |
|---|---|
| `PDFMac/` | Código de la app |
| `PDFMac/OperacionesPDF.swift` | Unir, dividir y aplicar un plan de páginas (reordenar, borrar, girar) |
| `PDFMac/Rangos.swift` | Interpreta rangos como «1-3, 5, 8-» |
| `PDFMac/Compresor.swift` | Perfiles de compresión y comprobaciones del resultado |
| `PDFMac/Herramientas/` | Una vista por herramienta; Rotar y Organizar comparten `VistaPaginas` |
| `PDFMacTests/` | Pruebas (Swift Testing) |
| `scripts/generar-corpus.swift` | Crea los PDF de prueba en `pruebas/corpus/generados/` |
| `scripts/linea-base.sh` | Comprime el corpus con los ajustes de Ghostscript y mide |
| `pruebas/corpus/propios/` | Tus PDF reales para probar. Nunca se suben a git |

## Plan

0. Preparación: proyecto, pruebas, corpus y línea base. **Hecho.**
1. Esqueleto y herramientas con PDFKit: unir, dividir, rotar, organizar. **Hecho** (falta confirmar el arrastre de miniaturas).
2. Compresión: perfiles fijos, Personalizado y analizador **hechos**; falta probar con PDF reales.
3. Conversiones: PDF↔imagen, OCR y Office a PDF **hechos**. PDF a Word, **hecho** en la 0.1.16.
4. Extras: marca de agua, numeración, contraseñas, PDF/A y firma. **Hecho.**

## Corpus de prueba

| Archivo | Qué simula |
|---|---|
| `01-texto.pdf` | Solo texto vectorial, 12 páginas (control: ya ocupa poco) |
| `02-fotos-movil.pdf` | 6 fotos de 12 MP en JPEG, como las de un móvil |
| `03-escaneado-gris.pdf` | Escaneo en gris a 300 ppp sin pérdida, papel no blanco y motas |
| `04-mixto.pdf` | Texto, gráfico vectorial e imágenes RGB sin comprimir |
| `05-cmyk-imprenta.pdf` | Imágenes y colores CMYK a 300 ppp, como un PDF de imprenta |
| `06-danado.pdf` | El mixto cortado al 60 % |

Las imágenes son sintéticas y bastante borrosas, así que disimulan la pérdida de
detalle fino. Para juzgar calidad de verdad hacen falta PDF reales en `propios/`.

## Línea base (Ghostscript 10.08, 8-dic-2026)

Reducción respecto al original con cada ajuste predefinido:

| Archivo | Original | /screen | /ebook | /printer | /prepress |
|---|---|---|---|---|---|
| 01-texto | 0,06 MB | 31 % | 31 % | 24 % | 24 % |
| 02-fotos-movil | 33,6 MB | 100 % | 100 % | 93 % | 86 % |
| 03-escaneado-gris | 2,05 MB | 81 % | 47 % | **−89 %** | **−173 %** |
| 04-mixto | 37,1 MB | 100 % | 100 % | 89 % | 74 % |
| 05-cmyk-imprenta | 15,4 MB | 100 % | 100 % | 90 % | 74 % |
| 06-danado | 22,2 MB | página en blanco, sin error | | | |

Lo que hay que tener en cuenta para la fase 2:

1. **Comprimir puede agrandar el archivo.** El escaneo en gris crece con /printer
   y /prepress. La app debe comparar y, si no gana nada, quedarse con el original.
2. **Ghostscript no avisa de un PDF dañado.** Devuelve un PDF de una página en
   blanco con código de salida 0. Hay que contar páginas antes y después; con
   `-dPDFSTOPONERROR` sí falla.
3. **/screen estropea el texto escaneado** (se pierden tildes) y deja puntos
   blancos en las fotos. /ebook se lee bien. El perfil Pantalla tendrá que ser
   más cuidadoso que /screen: remuestreo bicúbico y algo más de resolución en
   escaneos de texto.
4. Los porcentajes de 100 % son engañosos: a 72 ppp casi cualquier foto ocupa
   unos pocos KB. Calidad y tamaño hay que medirlos juntos.

## Fase 1: cómo funciona (8-dic-2026)

- Nunca se toca el original: todo se guarda en un archivo nuevo, y la app se
  niega a guardar encima de uno de los PDF de entrada.
- Cada resultado se escribe primero en un temporal, se vuelve a abrir y se
  cuentan las páginas. Solo si cuadra se coloca en su sitio.
- Rotar y Organizar trabajan sobre el documento abierto y solo quitan las
  páginas borradas, así que conservan el título y los marcadores (probado).
  Los formularios no se han probado todavía. Unir y Dividir crean documentos nuevos: el
  título de Unir es el nombre del archivo y Dividir copia el del original.
- PDFKit no guarda marcadores creados desde código (`outlineRoot`): la prueba
  de marcadores prepara su PDF con Ghostscript (pdfmark).
- PDFKit no infla el tamaño al unir (fotos + escaneo: 37,34 MB frente a 37,34 MB
  de los originales). Escribe la cabecera `%PDF-1.3`. Los resultados se abren bien en PDFKit y
  Ghostscript, pero falta comprobarlo con PDF reales en 1.7 y decidir en la
  fase 2 si conviene reescribir con Ghostscript para fijar la versión.
- Un PDF dañado como `06-danado.pdf` no llega a abrirse: se avisa al usuario.
  Los PDF con contraseña también se rechazan, con su propio aviso (contraseñas: fase 4).

Comprobado a mano en la app: dividir por rangos, unir dos archivos, girar todo
el documento y organizar con los botones (girar, mover, borrar). **Sin comprobar:**
reordenar arrastrando miniaturas en Organizar y arrastrando filas en Unir; los
arrastres simulados no hicieron efecto y no se sabe si el fallo es de la app.

## Fase 2: compresión (8-dic-2026, primera parte)

Perfiles propios en lugar de los predefinidos de Ghostscript. Cada opción se
comprobó una a una (Ghostscript ignora en silencio una opción mal escrita).

| Perfil | Imágenes | JPEG | Color |
|---|---|---|---|
| Pantalla | 150 ppp, bicúbico | QFactor 0,76 (el de /ebook) | a sRGB solo si hay imágenes CMYK (ver «Velocidad de Pantalla») |
| Impresión | 300 ppp, bicúbico | QFactor 0,15 (el de /prepress) | sin convertir (CMYK se queda) |
| Sin pérdida | sin remuestrear; JPEG tal cual, el resto Flate | no recomprime | sin convertir |

Todos: PDF 1.7, sin girar páginas, todas las fuentes incrustadas (también las
14 estándar, que /screen y /ebook dejan fuera) e imágenes repetidas una sola vez.

Reducción sobre el corpus:

| Archivo | Original | Pantalla | Impresión | Sin pérdida |
|---|---|---|---|---|
| 01-texto | 0,06 MB | 30 % | 23 % | 23 % |
| 02-fotos-movil | 33,6 MB | 100 % (0,17 MB) | 86 % | 0 % (no se guarda) |
| 03-escaneado-gris | 2,05 MB | 51 % | crece: no se guarda | 14 % |
| 04-mixto | 37,1 MB | 100 % (0,19 MB) | 74 % | 30 % |
| 05-cmyk-imprenta | 15,4 MB | 100 % (0,08 MB) | 74 % | 10 % |

Calidad (provisional: el corpus es sintético y borroso):
- Texto escaneado con Pantalla: se lee bien y conserva las tildes, cosa que
  /screen no hacía. A 120 ppp ya se ve borroso; por eso 150.
- Sin pérdida: las imágenes salen idénticas píxel a píxel. El texto y los
  gráficos cambian en algunos píxeles de borde (0,1-0,5 %), igual que con
  cualquier paso por Ghostscript; a simple vista no se distingue.
- La calidad JPEG de Pantalla no se ha podido juzgar con fotos de verdad.

Comprobaciones del resultado (cada una con su prueba):
- Antes: PDFKit tiene que poder abrir el original (si no, ni se llama a
  Ghostscript). No se usa `-dPDFSTOPONERROR`: rechaza PDF con la tabla xref
  rota que Ghostscript repara bien.
- Después: que se abra, tenga las mismas páginas y empiece por `%PDF-1.7`.
- Si no baja al menos un 1 %, no se guarda y se avisa.
- Ghostscript escribe en una ruta temporal: con «%» en la ruta de salida falla
  (lo toma como plantilla de número de página), aunque se escape.
- Cancelar termina Ghostscript y no deja archivos a medias.
- Se conservan título y marcadores. Los PDF con contraseña de propietario
  (permisos) se comprimen y el resultado sale **sin esas restricciones**.

## Fase 2: Personalizado y analizador (8-dic-2026, segunda parte)

### Perfil Personalizado

Cuatro ajustes, guardados entre sesiones: reducir resolución (sí/no y a cuántos
ppp: 72-600), calidad (sin pérdida, máxima, alta, media, baja) y color (sin
cambiar, RGB, grises). Si el valor guardado es raro o de otra versión, se
vuelve al de por defecto en vez de fallar.

Dos cosas de Ghostscript que obligaron a ajustar las opciones:
- Por defecto solo remuestrea si la imagen pasa de 1,5 veces la resolución
  pedida. Con 300 ppp, una imagen de 430 ppp se quedaba igual. Personalizado
  usa umbral 1,0: lo que pase de lo pedido, se baja.
- Los JPEG que no se remuestrean pasan tal cual (`PassThroughJPEGImages`), así
  que elegir «calidad baja» no cambiaba nada. Personalizado lo desactiva cuando
  la calidad no es «sin pérdida».

### Analizador

Panel lateral («Análisis» en la barra) con: tamaño, páginas, versión, cifrado,
imágenes (tamaño en píxeles, bytes, compresión, color y la resolución a la que
se ven) y fuentes (incrustadas o no). Debajo salen observaciones en texto llano
(por ejemplo, «hay imágenes a 430 ppp: Pantalla las bajará») y el botón
«Probar perfiles», que comprime en una carpeta temporal con los tres perfiles
fijos y el Personalizado y dice cuánto ocuparía cada uno, sin guardar nada.

Alcance: recorre el contenido de las páginas siguiendo las transformaciones,
los recursos heredados y los formularios anidados (con límite de profundidad y
protección contra bucles). No mira las imágenes en línea (`BI … EI`) ni las
apariencias de las anotaciones; en esos casos subestima.

### Verificado en la app

- El panel con el escaneo y con las fotos; «Probar perfiles» con el escaneo:
  Pantalla −50 %, Impresión no reduce, Sin pérdida −13 %, Personalizado −56 %.
- Al cambiar los ajustes se borran las medidas anteriores.
- Personalizado en grises: fotos de 35,2 MB a 0,12 MB, imágenes en gris a 149 ppp.
- Cancelar a mitad del segundo archivo no deja restos ni temporales.

Sin verificar: velocidad. Personalizado tardó más de 8 s con las fotos y
«Probar perfiles» unos 10 s con el escaneo; no se ha medido qué parte se lleva
el tiempo.

Pendiente: probar con PDF reales en `pruebas/corpus/propios/` y revisar la
calidad de cada nivel con fotos de verdad.

## Fase 3: PDF ↔ imagen (8-dic-2026, primera parte)

Sin Ghostscript: todo con PDFKit, Quartz e ImageIO.

### PDF a imagen

JPG (calidad 0,85) o PNG a 72, 150, 300 o 600 ppp, de todas las páginas o de
un rango. Una sola imagen va suelta (`informe-p3.jpg`); varias van en una
carpeta nueva con el nombre del PDF y el número con ceros (`informe-p03.jpg`)
para que se ordenen bien. No se pisa nada que exista.

- Se dibuja en sRGB sobre fondo blanco (un JPEG no tiene transparencia), con
  el giro de la página y su caja de recorte. La resolución va en el archivo.
- Las páginas CMYK salen en RGB.
- Límite de 100 millones de píxeles por página; si se pasa, se avisa y se
  pide menos resolución.
- Si falla o se cancela a mitad, se borra lo creado.

### Imagen a PDF

Varias imágenes, una por página, en el orden de la lista. Página A4 (por
defecto), Carta o ajustada a la imagen, y margen ninguno, pequeño o grande.
En A4 y Carta la página se pone apaisada si la imagen lo es, y la imagen se
reduce si no cabe pero nunca se amplía.

Medido antes de elegir cómo hacerlo (foto de 2000 × 1500):

| Entrada | Archivo | Quartz (`CGContext` PDF) | `PDFPage(image:)` |
|---|---|---|---|
| JPEG | 155 kB | 159 kB, JPEG copiado tal cual | 159 kB |
| HEIC | 73 kB | 566 kB, sin pérdida | 757 kB |
| PNG | 216 kB | 198 kB, sin pérdida | 730 kB |

Por eso se usa Quartz y las HEIC (y cualquier formato que no sea JPEG, PNG o
TIFF) se pasan antes a JPEG con calidad 0,9. Con eso entran como JPEG.

- La orientación EXIF de las fotos de móvil se aplica al dibujar, sin tocar los
  datos, así que el JPEG sigue pasando tal cual. Las ocho orientaciones se
  comparan en las pruebas con lo que muestra el propio sistema.
- Los TIFF de varias páginas (escaneos) dan una página por cada una.
- «Ajustada a la imagen» usa la resolución que diga la imagen; si no dice nada
  o dice 72 (lo normal en móviles, donde no significa nada), supone 150.
- Quartz escribe `%PDF-1.3`, la versión más antigua y la que más programas
  abren. Pasar el resultado por Ghostscript con el perfil Sin pérdida daría
  1.7 y algo menos de tamaño (517 → 478 kB en la prueba, 0,2 s) sin tocar los
  JPEG. Decidido (8-dic-2026): se queda en 1.3, sin pasar por Ghostscript.
- Quartz guarda una sola vez dos imágenes idénticas.

### Verificado en la app

- Imagen a PDF con un JPEG con orientación 6, una HEIC y un PNG: 3 páginas en
  A4 (la foto girada, vertical), 517 kB, JPEG y PNG sin recomprimir.
- PDF a imagen con `04-mixto`, páginas 2-4 a 150 ppp: carpeta `04-mixto` con
  3 JPG de 1240 × 1754 a 150 ppp; el texto se lee bien.

Sin verificar a mano: soltar archivos desde el Finder, reordenar la lista de
imágenes arrastrando, Cancelar (sí cubierto por las pruebas), la salida PNG,
las opciones de tamaño de página y margen, listas largas de fotos grandes y
fotos HEIC de un iPhone de verdad (las pruebas usan HEIC sintéticas).


## Fase 3: reconocer texto (OCR) (8-dic-2026, segunda parte)

Con Vision (`VNRecognizeTextRequest`, nivel preciso, español e inglés). Cada
página sin texto se dibuja a 300 ppp (menos si es enorme), se reconoce y se le
añade el texto como capa invisible encima, línea a línea, ajustado al ancho y
a la inclinación de cada línea. Las páginas que ya tienen texto se dejan como
están; si todas lo tienen, se avisa y no se crea nada. Se guarda una copia con
«-ocr» junto al original.

Cómo se añade la capa: el documento crea sus páginas como una subclase de
`PDFPage` (con el delegado) que dibuja el texto después del contenido, y
PDFKit usa ese dibujo al guardar. Comprobado con pruebas:
- La página se ve igual píxel a píxel y los JPEG se guardan con los mismos bytes.
- Se conservan título, marcadores y enlaces.
- El texto cae en su sitio en páginas normales, con caja desplazada o
  recortada, y giradas.

Tres cosas de PDFKit que costó encontrar:
- Mientras guarda, la página dice no tener giro, así que la transformación al
  espacio de la página se calcula al reconocer, no al dibujar.
- Las páginas las crea PDFKit con un inicializador propio que no inicializa las
  propiedades de Swift: el estado va como objeto asociado.
- PDFKit avisa en el registro de que una subclase que dibuja obliga a
  redibujar todas las páginas al guardar. En las pruebas las imágenes y el texto
  existente salen intactos, pero el PDF pasa a 1.3 como en el resto de
  herramientas de PDFKit.

Tiempos: la primera vez que se usó Vision en este Mac tardó 55 s en la
primera página (el sistema preparaba el modelo); después, unos 0,3 s por
página. La vista avisa de que la primera vez puede tardar. Cancelar durante
esa espera llama a `cancel()` de la petición, pero no se ha podido probar
(la espera ya no se repite).

Una página con cualquier texto (un encabezado, un sello) cuenta como «con
texto» y no se reconoce.

Al guardar se comprueba que cada página reconocida tenga texto; si no, se
borra la copia y se avisa.

Documento mixto (escaneo + fotos con texto + CMYK, 12 páginas): las 12
imágenes salen con la misma compresión, color y bytes; las fuentes siguen
incrustadas y el texto de las 8 páginas que ya lo tenían es idéntico.

### Verificado en la app

- `03-escaneado-gris` (4 páginas): unos 4 s. En Vista Previa, buscar
  «rigidez» la encuentra en las 4 páginas y la marca encima de la palabra.
- Un escaneo girado (/Rotate 90): reconocido en su sitio.
- Cancelar: «Cancelado. No se ha guardado nada.»

Escanear, reconocer y luego comprimir funciona: el mixto con OCR pasó de 5,5
a 1,6 MB con Ghostscript a 150 ppp y el texto se sigue buscando igual.

Sin verificar: escaneos reales (torcidos, con manchas, a dos columnas), letra
manuscrita, tablas e idiomas distintos de español e inglés.

## Fase 4: marca de agua y numeración (8-dic-2026, primera parte)

Las dos usan la misma capa que el OCR, ahora en `PDFMac/CapaPagina.swift`
(`DocumentoConCapas`): se dibuja encima del contenido sin tocarlo y se
conservan imágenes, marcadores, título y enlaces. Cada dibujo trabaja en la
página tal como se ve, así que las posiciones salen bien con cualquier giro
(0, 90, 180 y 270, con pruebas) y con la caja de recorte desplazada.

- **Marca de agua**: texto en todas las páginas, gris, rojo o azul, opacidad
  del 10 al 100 %, en diagonal (de abajo a la izquierda a arriba a la derecha)
  u horizontal, en tres tamaños. Va en el centro.
- **Numeración**: seis posiciones a 1 cm del borde, formatos «3», «Página 3»,
  «Página 3 de 12» y «3 / 12», tamaño de 8 a 24 pt, primer número y página
  desde la que se empieza (la portada no cuenta para el total).
- Ambas tienen vista previa de la página, que se rehace al cambiar un ajuste.
  Una prueba comprueba que la vista previa y el archivo guardado coinciden.
- Se guarda una copia junto al original con «-marca» o «-numerado».

Decisiones:
- Se dibujan como contornos de letra, no como texto. Así no aparecen al
  buscar o copiar, no hay que incrustar fuentes y un escaneo numerado o con
  marca sigue contando como «sin texto» para el OCR. Aun así es mejor pasar el
  OCR antes: la marca encima de las letras empeora el reconocimiento.
- La opacidad es transparencia de PDF; se ve bien en PDFKit y en Ghostscript.
  La transparencia no está permitida en PDF/A-1, lo que habrá que tener en
  cuenta en la herramienta de PDF/A.
- Al guardar se dibuja la primera página marcada en pequeño y se compara con
  el original: si no cambia nada, se borra la copia y se avisa.

### Verificado en la app

- Marca «BORRADOR» horizontal en `04-mixto`: la vista previa cambia al
  cambiar texto y dirección; el archivo, dibujado con Ghostscript, lleva la
  marca translúcida sobre la foto y el gráfico.
- Numeración de un escaneo girado (/Rotate 90): el número sale abajo en el
  centro y derecho, en la vista previa y en el archivo.

Sin verificar a mano: posiciones arriba y a la izquierda/derecha, formatos con
total, empezar en otra página y los colores rojo y azul (las pruebas cubren
posiciones, giros, cuentas y la opacidad).

## Fase 4: contraseñas (8-dic-2026, segunda parte)

Una sola herramienta, «Proteger con contraseña», que hace una cosa u otra según
el PDF elegido: si no tiene protección, la pone; si la tiene, la quita.
Se guarda una copia junto al original con «-protegido» o «-sin-contrasena».

- **Proteger**: contraseña para abrir (se escribe dos veces) y, si se quiere,
  límites: impedir imprimir, copiar o modificar. Con límites hace falta una
  segunda contraseña, distinta, para quitarlos; si fuera la misma, quien abre el
  PDF tendría todos los permisos y los límites no servirían de nada.
- **Quitar**: con la contraseña actual. Si el PDF se abre sin contraseña y solo
  tiene límites, se quitan sin pedir nada, como hace iLovePDF.

Decisiones:
- Se cifra con qpdf, AES de 256 bits. PDFKit solo cifra con RC4 de 128 bits
  (método antiguo que PDF 2.0 ya no admite) y reescribe el archivo en PDF 1.3.
  qpdf deja el resto del archivo tal cual; solo sube la versión a 1.7, que es
  la mínima para AES-256.
- Al proteger solo se admiten caracteres ASCII imprimibles (letras sin tilde,
  números, espacios y signos). Comprobado: PDFKit no abre un PDF cuya contraseña
  lleve «á» o «ñ», ni con AES-128 ni con AES-256, así que Vista Previa tampoco.
  Al quitar se admite cualquier carácter, porque el PDF puede venir de otro
  programa, y qpdf sí las entiende.
- Las contraseñas no aparecen en la lista de procesos: los argumentos de qpdf
  van por la entrada estándar (`@-`). La salida de qpdf nunca se muestra, porque
  puede incluir la contraseña; los errores son mensajes fijos.
- Antes de colocar el resultado se abre con PDFKit y se comprueba: que pide la
  contraseña, que se abre con ella, que tiene justo los límites pedidos y que
  conserva las páginas. Si algo falla, no queda ningún archivo.
- Los límites dependen de que el lector los respete. Vista Previa y Acrobat lo
  hacen; otros programas (el propio qpdf, por ejemplo) los ignoran si se abre
  con la contraseña de abrir.
- El resto de herramientas siguen rechazando los PDF con contraseña, con un
  aviso que manda a esta herramienta.

Pruebas: cifrado AES-256 (R6) comprobado con qpdf, contraseña con espacios,
límites y sus dos contraseñas, quitar la protección propia, una de PDFKit (RC4),
una con tildes hecha por otro programa y una de solo límites, contraseña
incorrecta sin dejar archivos, y que índice, título y texto se conservan.

### Verificado en la app

- La herramienta detecta el estado del PDF: uno sin proteger muestra el
  formulario de proteger; uno con solo límites, «Quitar límites».
- Al activar un límite aparece el campo de la contraseña para quitarlos.
- Quitar límites de un PDF con impresión y copia bloqueadas: la copia sale sin
  cifrar y Vista Previa la deja imprimir sin pedir nada. Con el original pedía
  contraseña para imprimir.
- Vista Previa pide contraseña al abrir un PDF cifrado con AES-256 por qpdf.

Sin verificar a mano: escribir contraseñas en la app (proteger y quitar) y
abrir en Vista Previa un PDF protegido por la app. La herramienta de control
no puede escribir en campos de contraseña; esos casos los cubren las pruebas.

## Fase 4: PDF/A (8-dic-2026, tercera parte)

«Convertir a PDF/A» guarda una copia en PDF/A-2b con «-pdfa» junto al original.
Solo nivel 2b: en PDF/A-1 Ghostscript convierte en imagen las páginas con
transparencia (una con marca de agua pasaba de 39 a 116 MB y perdía el texto).

Cómo se hace:
1. **Reparar el texto.** En modo PDF/A, Ghostscript convierte las fuentes
   TrueType en fuentes CID y solo conserva la relación con las letras si el
   original traía una tabla ToUnicode. Los PDF de macOS (Quartz) no la traen:
   sin arreglo, el resultado se veía igual pero el texto ya no se podía buscar
   ni copiar (de 37.322 caracteres quedaban 11). Antes de convertir, qpdf
   añade esa tabla a las fuentes simples que no la tienen, solo con
   codificaciones conocidas (Mac y WinAnsi; las TrueType sin codificación de
   Quartz usan la de Mac). Si con la tabla PDFKit no lee exactamente el mismo
   texto que en el original, se descarta y se convierte el original.
2. **Ghostscript sin tocar los colores**, para que las fotos JPEG pasen tal
   cual. Las imágenes que no eran JPEG se guardan sin pérdida (Flate): por
   defecto Ghostscript las volvía a comprimir en JPEG (`04-mixto`: de 38,9 a
   1,9 MB). Por eso el resultado puede ocupar más que el original.
3. **Validar con veraPDF** (perfil 2b fijo). Si no cumple, normalmente por
   colores CMYK o RGB de dispositivo que no casan con el perfil sRGB, se repite
   pasando los colores a RGB. Si tampoco cumple, no se guarda nada. Sin veraPDF
   se pasa directamente a RGB y el resultado sale marcado «sin validar», con
   una comprobación básica (versión, metadatos PDF/A y perfil de color).
4. **Comprobar** que tiene las mismas páginas y comparar el texto con el del
   original. Si se ha perdido texto, se guarda igualmente pero con un aviso en
   naranja que dice cuántos caracteres.

Medido con veraPDF (todos cumplen 2b) y comparando el texto con PDFKit:
- Corpus, PDF hechos con la app (marca, numeración, OCR) y cuatro PDF de
  iconos del sistema: texto idéntico. Las fotos del móvil quedan en el mismo
  tamaño (35 MB): los JPEG no se tocan.
- PDF grandes del sistema: idénticos dos de cuatro. En los otros se pierde la
  ligadura «ff» (82 de 583.000 caracteres) y un 1 % del texto de un PDF en
  chino. Ghostscript sin PDF/A ya pierde parte de eso, así que la compresión
  también lo hace.

Ghostscript con `-dPDFACompatibilityPolicy=1` quita en silencio lo que PDF/A no
permite (JavaScript, por ejemplo). veraPDF garantiza que el resultado cumple,
no que conserve todo; las comprobaciones de páginas y texto cubren lo
principal.

### Verificado en la app

- `01-texto` (12 páginas): «cumple PDF/A-2b según veraPDF», 56 KB. El texto
  que extrae PDFKit es idéntico al del original.
- Un PDF con color CMYK de dispositivo: el primer intento no cumple y la app
  repite pasando a RGB; el mensaje lo dice («Los colores se han pasado a RGB»).
- Durante la conversión se ven los pasos («Validando con veraPDF…»).

Sin verificar a mano: el aviso naranja de texto perdido y el caso sin veraPDF
(los cubren las pruebas).

## Fase 4: firma (8-dic-2026, cuarta parte)

«Firmar» pone en una página una firma dibujada a mano con el ratón o el
trackpad. Es una imagen de la firma, sin certificado digital: no sirve donde
se pida firma electrónica con certificado. La copia lleva «-firmado» y, si el
PDF ya tenía una firma digital, la pierde, porque el archivo se reescribe.

- **Dibujo.** Se dibuja una vez en un lienzo y se guarda como trazos
  (`Firma`), ajustados a su propia caja. El grosor va en la misma unidad, así
  que la firma se ve igual a cualquier tamaño. Un toque suelto (el punto de
  una i) se dibuja como un círculo. Los trazos se suavizan con curvas por los
  puntos medios.
- **Guardado.** Una sola firma, en
  `~/Library/Application Support/local.pdfmac.app/Firma/firma.json`, con
  permisos 0600 (carpeta 0700). «Dibujar otra» la sustituye y «Borrar firma»
  la quita, con confirmación.
- **Colocación.** Se elige página, tamaño (10–80 % del ancho) y color (negro o
  azul). La firma se arrastra sobre la vista previa o se pone con un clic. La
  vista previa dibuja el mismo contorno que irá al PDF (`Firmar.marco` y
  `Firma.camino`), y el marco nunca se sale de la página.
- **En el PDF.** Va como contorno vectorial en la capa de página (la misma de
  la marca de agua), así que el contenido original no se toca. Después de
  guardar se comprueba que la página firmada cambió.

Las pruebas (`PruebasFirma`) dibujan una «L» y comprueban que sale derecha y
en su sitio con giros de 0, 90, 180 y 270 grados y caja de recorte
desplazada. Para asegurar que la prueba sirve, se quitó a propósito el volteo
vertical: falló en los cuatro giros. La firma de las pruebas se guarda en una
carpeta temporal, nunca en la real.

### Verificado en la app

- Dibujar con el ratón: trazos, raya y un punto suelto. «Guardar firma» la
  muestra en miniatura y crea `firma.json` con permisos 0600.
- Arrastrar la firma, pasar a azul y a la página 2: la copia
  `01-texto-firmado.pdf` tiene la firma en la página 2, en el mismo sitio que
  en la vista previa. La página 1 queda limpia, las 12 páginas siguen y el
  texto es idéntico.
- «Borrar firma» pide confirmación y borra el archivo.

Sin verificar a mano: dibujar con el trackpad (con el ratón simulado sí
funciona; en segundo plano el lienzo no recibe los trazos, hay que tener la
ventana delante).

## Fase 3: Office a PDF (8-dic-2026, tercera parte)

«Office a PDF» convierte documentos de Word, Excel y PowerPoint (también
`.odt`, `.ods`, `.odp`, `.rtf` y `.csv`) en PDF con LibreOffice, sin abrir
ventanas. Admite varios a la vez y guarda cada PDF junto a su original, con
el mismo nombre. Solo en ese sentido: PDF a Word nunca queda exacto y
necesitaría otra herramienta, así que se deja fuera por ahora.

Lo que se comprobó a mano con `soffice` antes de escribir el código:

- **Tiempo.** Alrededor de 1 segundo por archivo, y 1,6 con un perfil nuevo.
  La primera vez tras instalar, unos 8.
- **Salida.** PDF 1.7 con las fuentes incrustadas, sin opciones extra.
- **El código de salida no sirve.** Con un `.xlsx` dañado dice «source file
  could not be loaded» y sale con 0. Lo que cuenta es que aparezca un PDF que
  PDFKit abra con alguna página.
- **Archivos dañados.** Un `.docx` de bytes al azar lo «convierte» como texto y
  sale un PDF de basura. Por eso la app mira los primeros bytes antes:
  ZIP para `.docx`/`.xlsx`/`.pptx`/OpenDocument, OLE para `.doc`/`.xls`/`.ppt`,
  `{\rtf` para RTF y sin bytes nulos para CSV. Un `.docx` con contraseña va
  dentro de un contenedor OLE: se avisa de que tiene contraseña.
- **Cortar a medias** no deja procesos de LibreOffice ni estropea el perfil.
- **Imágenes enlazadas a internet.** Con una imagen enlazada a un servidor
  local, LibreOffice no hizo ninguna petición.

Cómo se hace:

- Cada tanda usa un perfil de LibreOffice propio y temporal
  (`-env:UserInstallation`): si el usuario tiene LibreOffice abierto, el
  trabajo no se le pasa a esa copia, y no queda nada guardado.
- Cada archivo sale a una carpeta temporal y luego se mueve junto al original
  con un nombre libre. LibreOffice sobrescribe sin avisar, y `informe.docx` e
  `informe.xlsx` darían los dos `informe.pdf` (la app crea `informe (2).pdf`).
- Uno a uno, con un límite de 120 segundos por archivo. Un archivo que falla
  no detiene los demás; al final se dice cuáles fallaron y por qué.

Avisos en la pantalla: las fuentes que no están en este Mac se sustituyen y el
texto puede moverse, y las hojas de cálculo se reparten en páginas según su
configuración de impresión.

Las pruebas (`PruebasOffice`) generan los `.docx`, `.xlsx` y `.pptx` con el
propio LibreOffice a partir de RTF, CSV y ODF plano, porque no hay Word ni
PowerPoint. Es decir, LibreOffice lee sus propios archivos: la fidelidad con
documentos hechos en Microsoft Office no está comprobada.

### Verificado en la app

- Cuatro documentos a la vez (Word, Excel, PowerPoint y un `.docx` dañado):
  «3 PDF guardados. «dañado.docx» está dañado o no es lo que dice su
  extensión.». Mientras trabaja se ve «Convirtiendo 2 de 4…». Los tres PDF son
  1.7, con 2, 1 y 2 páginas, y no queda ningún proceso de LibreOffice.

Sin verificar: documentos reales hechos con Word, Excel o PowerPoint, y uno
con contraseña (LibreOffice no deja crearlo desde la línea de órdenes).

## Velocidad de Pantalla y Personalizado (8-dic-2026)

«Probar perfiles» tardaba unos 16 s con `02-fotos-movil`. Medido perfil a
perfil con Ghostscript:

| Archivo | Pantalla | Impresión | Sin pérdida | Personalizado (por defecto) |
|---|---|---|---|---|
| 02-fotos-movil | 12,9 s | 1,0 s | 1,1 s | 0,8 s |
| 03-escaneado-gris | 5,5 s | 0,3 s | 0,4 s | 0,2 s |
| 04-mixto | 3,3 s | 0,8 s | 3,6 s | 0,4 s |

La causa es convertir los colores (`/sRGB` o `/Gray`). Las imágenes llevan
perfil de color (ICC) y Ghostscript las convierte píxel a píxel a tamaño
completo, antes de reducirlas: unos 0,15 s por megapíxel (73 MP en
`02-fotos-movil`). Pantalla con el color sin convertir tarda 1,1 s.

Convertir apenas reduce, salvo con CMYK:

| Archivo | Sin convertir | A sRGB |
|---|---|---|
| 02-fotos-movil | 187 KB | 179 KB |
| 03-escaneado-gris | 1.031 KB | 1.072 KB |
| 04-mixto | 206 KB | 198 KB |
| 05-cmyk-imprenta | 164 KB | 89 KB |

Cambio: Pantalla solo pasa a sRGB si el analizador encuentra imágenes CMYK (u
otros espacios de color de imprenta). Si no puede analizar el archivo,
convierte, como antes. Con un PDF de texto sin imágenes pierde unos 5 KB
(48 → 53 KB en `01-texto`).

Descartado:
- `-dUseFastColor`: solo ahorra un tercio y se salta los perfiles de color.
- Dos pasadas (reducir sin pérdida y luego convertir): más rápido, pero en la
  segunda pasada Ghostscript no vuelve a elegir JPEG y el PDF de fotos sale
  de 4,1 MB en vez de 179 KB.
- Recomprimir siempre los JPEG (`-dPassThroughJPEGImages=false`): no ayuda.
  Con un PDF de JPEG ya a 150 ppp, el archivo crece igual que antes con sRGB.

Personalizado sigue convirtiendo si se elige color «RGB» o «Escala de grises»,
porque es lo que se pide. Debajo del selector hay una nota que avisa de que
tarda más con muchas fotos.

Verificado en la app con `02-fotos-movil`: con Personalizado sin cambiar el
color, «Probar perfiles» termina en menos de 5 s (antes, unos 16). Con
Personalizado en escala de grises tarda unos 15 s, por esa conversión.

## Categorías de la ventana principal (9-dic-2026, versión 0.1.0)

Arriba en el centro hay una barra con «Todos», «Ordenar PDF», «Optimizar PDF»
y «Convertir PDF». Está inspirada en la de la app TV de Apple: una cápsula
oscura con la opción elegida resaltada en otra cápsula clara que se desliza
al cambiar.

| Categoría | Herramientas |
|---|---|
| Ordenar PDF | Unir PDF, Dividir PDF, Rotar páginas, Organizar páginas |
| Optimizar PDF | Comprimir PDF, Reconocer texto (OCR) |
| Convertir PDF | PDF a imagen, Imagen a PDF, Office a PDF, Convertir a PDF/A |
| Solo en «Todos» | Marca de agua, Numerar páginas, Proteger con contraseña, Firmar |

Cada herramienta tiene como mucho una categoría (`Herramienta.categoria`); sin
categoría, solo sale en «Todos». Para añadir una categoría basta un caso más en
`Categoria` y asignarlo en `categoria`. La app recuerda la última elegida.

La barra está fuera de la zona que se desplaza: dentro, se movía unos
8 píxeles cuando aparecía la barra de desplazamiento (con «Todos» hay más
herramientas que caben). Cada opción reserva el ancho de su texto en negrita,
para que la barra tampoco se mueva al cambiar de opción.

Verificado en la app: cada categoría muestra sus herramientas, la barra no se
mueve al cambiar de opción, al cerrar y abrir la app sigue elegida la última
categoría, y abajo a la derecha pone «Versión 0.1.0 · en desarrollo».

## PDF a Markdown (12-dic-2026, versión 0.1.1)

Herramienta nueva en «Convertir PDF». Convierte uno o varios PDF en `.md`
junto al original (`informe.md`, o `informe (2).md`), con vista previa y
botón «Copiar».

Antes de elegir cómo hacerlo se probaron dos fuentes con un PDF de Writer que
tenía títulos de tres niveles, tabla, listas y dos enlaces:

- **Texto del PDF con PDFKit.** Es exacto, trae el tamaño de letra (24, 18 y
  14 pt para los tres niveles) y los enlaces de las anotaciones. Pero la tabla
  sale como líneas sueltas y no se sabe dónde empieza una lista.
- **`RecognizeDocumentsRequest` de Vision** (macOS 26 en adelante). Da
  párrafos, listas con sus elementos y tablas con filas y celdas, también en
  escaneos. No da niveles de encabezado (solo un «título»), no ve los enlaces
  ocultos y juntó la cabecera de la tabla en una celda.

Se usan las dos: Vision para la estructura y, si la página tiene texto, el
texto del PDF dentro de cada bloque. Se descartaron markitdown, docling y
pymupdf4llm porque obligan a instalar Python y sus paquetes (docling, varios GB).

Cosas que costó encontrar:

- **`PDFPage.characterBounds(at:)` no cuenta los saltos de línea**: a partir
  de cada línea, la posición devuelta es la del carácter siguiente, y el texto
  de cada bloque salía corrido unas letras. `selection(for: NSRange)` sí casa
  con el texto; es lo que se usa.
- **Vision no siempre da los párrafos en orden.** Con las opciones de idioma
  puestas, colocó un título detrás de la tabla que lo seguía. Los bloques se
  ordenan por posición, de arriba abajo, y en los tramos a dos columnas
  primero la izquierda entera.
- **Cabeceras de tabla juntas.** Con los límites de filas y columnas que dan
  las demás celdas, cada letra del texto del PDF se coloca en su celda. En los
  escaneos se hace lo mismo con las palabras de una segunda pasada de
  reconocimiento (`RecognizeTextRequest`), que da la posición de cada palabra.
- **Textos cortos en tablas escaneadas.** Vision perdió «T1» y «T3» (pegados al
  borde de la celda) en el escaneo de prueba; analizar a 300 ppp o quitar la
  corrección de idioma lo empeoraba. Queda como limitación.
- **Falsos títulos.** Vision marca como «título» frases sueltas que empiezan en
  minúscula. Con texto del PDF manda el tamaño de letra; el título de Vision
  solo se usa en escaneos, y nada que empiece en minúscula es encabezado.
- **Arranque en frío.** Lo normal es 0,4 s por página (15 páginas de un PDF de
  licencias de Xcode, 6,5 s). Algunas veces, al empezar, Vision tarda de 40 a
  57 s en preparar el modelo; la vista lo avisa.

Encabezados: el tamaño normal es el más frecuente contando caracteres. Un
párrafo corto (hasta 150 caracteres y 3 líneas) con letra al menos un 15 % más
grande es encabezado; los tamaños se ordenan en `#`, `##` y `###`. Un párrafo
corto entero en negrita, sin punto final, va un nivel por debajo de los
anteriores. En el PDF de licencias, donde todos los títulos van en negrita al
mismo tamaño que el texto, salen todos como `#`.

Encabezados y pies repetidos: bloques cortos en el 12 % de arriba o de abajo
de la página cuyo texto, con los números cambiados por «#», sale en al menos
la mitad de las páginas (y en tres o más). En `01-texto` quita el «Página N»
de cada página.

Escapes: `*`, `` ` `` y `\`, y un párrafo que empiece como «# », «- » o «1. ».
Los guiones bajos y corchetes se dejan para que el texto siga leyéndose bien.
En las celdas, `|` va escapado.

Las pruebas (`PruebasMarkdown`) usan un PDF de LibreOffice hecho desde HTML,
uno dibujado con CoreText de cuatro páginas con encabezado y pie, la misma
página girada y una copia escaneada (JPEG).

### Verificado en la app

- Dos PDF a la vez (el informe de prueba y 15 páginas de licencias): los dos
  con marca verde, «2 archivos .md guardados» y un `.md` junto a cada PDF.
- La vista previa del informe muestra títulos, enlace, listas y tabla; al
  pulsar el otro archivo cambia a su Markdown.
- «Copiar» muestra «Copiado» y el portapapeles tiene el Markdown entero.

Sin verificar a mano: cancelar a mitad y un PDF escaneado en la app (los
cubren las pruebas).

## Censurar PDF (12-dic-2026, versión 0.1.2)

Herramienta nueva en una categoría nueva, «Seguridad PDF», junto a Proteger y
Firmar. Tapa zonas marcadas a mano, buscando un texto o detectando datos
(correos, DNI/NIE, teléfonos, fechas y números largos).

PDFKit no tiene censura de verdad: solo la anotación de tipo «redact», que pone
un rectángulo encima y deja el texto debajo. Así que cada página con marcas se
rehace como imagen a 200 ppp con los rectángulos pintados, y encima va,
invisible, el texto que no estaba tapado (con el mismo dibujo que el OCR).

Antes de elegir cómo guardar se probó qué arrastra PDFKit, con un PDF escrito a
mano en Helvetica estándar para que el texto saliera legible en los bytes. Ese
PDF tenía el nombre en el texto, en un campo de formulario, en una nota, en un
marcador, en el título, en el XMP, en un adjunto y en el `/ActualText` de la
estructura etiquetada. Los bytes se miraron descomprimidos con
`qpdf --qdf`.

- **Cambiar la página dentro del mismo documento** quita el contenido, el
  campo y la nota, pero deja el XMP y el marcador. El marcador sigue aunque se
  ponga `outlineRoot = nil`.
- **Un `PDFDocument` nuevo** con las páginas copiadas no lleva nada de eso. Es
  lo que se usa. El título, el autor y los marcadores se copian aparte solo si
  el usuario lo pide, y sin los que contengan algo de lo tapado.

Detalles:

- **Palabras enteras en la capa invisible.** Una palabra que roza un
  rectángulo se descarta entera. Las posiciones salen de
  `selection(for: NSRange)`, no de `characterBounds(at:)` (ver PDF a Markdown).
- **Notas en otras páginas.** La búsqueda solo ve el texto de las páginas. Si
  una nota, un campo o un enlace de cualquier página contiene algo de lo
  tapado, se quita.
- **Comprobación al final.** Se vuelve a abrir la copia y se mira que ningún
  carácter quede con el centro dentro de un rectángulo, que el centro de cada
  rectángulo salga negro y que nada de lo buscado o detectado aparezca en el
  texto, las notas, los marcadores ni los metadatos. Lo que el usuario
  desmarcó a propósito en otro sitio no cuenta. Si algo falla, se borra la
  copia.
- **Búsqueda.** Sin mayúsculas ni tildes: cada vocal se busca con sus
  variantes acentuadas, para que las posiciones sigan siendo las del texto
  original. Va como palabra completa («Ana» no marca «Mariana») y con cualquier
  espacio o salto de línea entre palabras.
- **Escaneos.** Se reconocen al abrir el archivo y se guardan las palabras con
  su posición. Al escanear el PDF de prueba, PDFKit pintó también el valor del
  campo del formulario, así que el nombre salía dos veces. Vision leyó la «Z»
  del DNI como «2».

Las pruebas (`PruebasCensura`) cubren la búsqueda, la detección, el PDF con el
nombre en todos los rincones (y luego buscan en sus bytes), los marcadores
conservados, las marcas desmarcadas, que no se guarde si queda algo, una
página girada con un rectángulo a mano y una página escaneada.

### Verificado en la app

- Informe ficticio de 2 páginas: «lucia ejemplar» marcó «Lucía Ejemplar» dos
  veces; «Detectar» encontró el DNI, dos teléfonos y el correo; un rectángulo a
  mano tapó un nombre.
- La copia: el texto no tapado se puede copiar, lo tapado no está ni en el
  texto ni en los bytes, y el título (que llevaba el nombre) desapareció. Pesa
  300 KB, contra 2 KB del original.

Sin verificar a mano: un escaneo y un PDF largo en la app.

## Categoría «Editar PDF» (12-dic-2026, versión 0.1.3)

Marca de agua y Numerar páginas eran las únicas que solo salían en «Todos».
Ahora forman «Editar PDF», como en iLovePDF, la última de la barra. Rotar se
queda en Ordenar, junto a Organizar páginas, que también gira.

`Herramienta.categoria` ya no es opcional: una herramienta nueva sin
categoría no compila. La prueba de categorías comprueba que cada herramienta
sale en la suya y solo en esa, y que no hay categorías vacías.

## Reparar PDF (13-dic-2026, versión 0.1.4)

Herramienta nueva en «Optimizar PDF», como en iLovePDF. No hace falta
instalar nada nuevo: usa qpdf y Ghostscript, que ya estaban.

Antes de escribirla se estropeó a propósito el PDF de licencias de Xcode
(15 páginas) de cinco maneras, para ver qué recupera cada programa:

| Daño | PDFKit lo abre | qpdf | Ghostscript |
|---|---|---|---|
| Cortado al 60 % | No | Falla | 15 páginas, con todo el texto |
| Sin tabla de objetos ni trailer | No | 15 páginas | 15 páginas |
| Posiciones de la tabla desplazadas | Sí | Sin avisos | 15 páginas |
| 2 KB puestos a cero en medio | Sí | 15, la 12 en blanco | 15, la 12 en blanco |
| Texto que no es un PDF | No | Falla | Código 1, pero deja un PDF de una página |

Con eso:

- **Primero qpdf**, porque conserva el documento. Si falla o avisa, también
  Ghostscript, y gana el que saque más páginas con algo dibujado (si
  empatan, qpdf).
- **Ghostscript solo vale si termina con 0.** Además, con un archivo que
  solo tiene la cabecera `%PDF-` termina bien y saca una página en blanco.
  Por eso una página cuenta solo si tiene texto o algún píxel no blanco
  (dibujada a 18 ppp), y un resultado todo en blanco no se guarda.
- **Antes de nada** se mira que haya `%PDF-` en el primer kilobyte: si no,
  «no es un PDF».
- Las páginas en blanco del resultado se cuentan y se avisa: o se perdieron o
  ya lo eran.
- PDFKit abre por su cuenta muchos PDF rotos (sin tabla de objetos, por
  ejemplo), así que «se abre en el Mac» no quiere decir que esté sano: otros
  lectores pueden negarse.

Pruebas (`PruebasReparar`): un PDF sano, uno sin tabla de objetos, uno
cortado, uno con el contenido de una página borrado, con solo uno de los dos
programas o ninguno, un archivo que no es PDF, uno con solo la cabecera y uno
con contraseña.

### Verificado en la app

- El PDF de licencias cortado al 60 %: «reparado con Ghostscript», 15 páginas
  con todo su texto.
- El que tiene 2 KB a cero: «reparado con qpdf», y avisa de que 1 página sale
  en blanco (la 12, la que estaba en el trozo borrado).

## HTML a PDF (13-dic-2026, versión 0.1.5)

Herramienta nueva en «Convertir PDF». Usa WebKit, que trae macOS: no hace
falta instalar nada.

- **Por páginas, no una tira.** `WKWebView.createPDF` saca la página entera
  en una sola hoja larga. Se usa en cambio `printOperation` con un
  `NSPrintInfo` que guarda en archivo: corta en páginas, respeta las reglas
  CSS de impresión y conserva texto y enlaces.
- **`run()` se queda colgado** con WKWebView, sin error. Hay que lanzar la
  impresión con `runModal(for:)` sobre una ventana que nunca se muestra.
- **Fondos:** con `shouldPrintBackgrounds` el título azul de la prueba sale
  azul; sin él, en blanco. Se deja como casilla, apagada por defecto, como en
  Safari.
- **Carga:** se espera al `didFinish`, a `document.fonts.ready` y 0,6 s más
  para lo que pinte JavaScript. Un error 404 o 500 también «termina de
  cargar», así que se mira el código de respuesta. Límite de 45 s.
- **Sin datos guardados** (`nonPersistent`): cada conversión empieza sin
  cookies.
- El nombre de una web sale del título, que solo se sabe tras cargarla: se
  guarda con el nombre del servidor y luego se renombra.

Pruebas (`PruebasHTML`): direcciones válidas y no válidas, nombre desde el
título, texto y enlace en el PDF, varias páginas, papel, orientación y
márgenes, fondos con y sin la casilla, y archivo inexistente o servidor que no
responde sin dejar nada.

### Verificado en la app

- es.wikipedia.org/wiki/Portable_Document_Format: «PDF - Wikipedia, la
  enciclopedia libre.pdf» en Descargas, 8 páginas A4, igual que la imprime
  Safari.

## Recortar PDF (13-dic-2026, versión 0.1.6)

Herramienta nueva en «Editar PDF». Solo usa PDFKit.

- **Caja de recorte.** Se cambia la `/CropBox` de cada página y nada más,
  como hacen Vista Previa e iLovePDF. El contenido no se toca: texto, enlaces
  y calidad se quedan igual, y lo de fuera sigue en el archivo.
- **Márgenes según se ve la página.** El usuario piensa en la página girada;
  la caja se guarda sin girar. `Recorte.cajaNueva` traduce los cuatro
  márgenes según el giro (PDF gira en el sentido de las agujas del reloj). La
  prueba pone un cuadrado rojo arriba a la izquierda, gira la página 0, 90,
  180 y 270° y comprueba que al dejar solo la esquina donde se ve, el rojo
  sigue ahí, y que con la esquina opuesta desaparece.
- **Automático.** La página se dibuja a 72 ppp y se busca el primer y el
  último píxel que no sea casi blanco (< 245) en cada dirección. Una página
  en blanco se deja igual. El recorte nunca baja de 1 cm por lado.
- **Comprobación.** Tras guardar se vuelve a abrir y se mira que cada caja
  coincida, con medio punto de margen.
- **Ghostscript conserva el recorte**: Comprimir o Reparar un PDF recortado
  no lo deshace.

### Verificado en la app

- El recuadro se dibuja arrastrando y sus bordes se mueven; los milímetros se
  actualizan solos. Al principio no respondía: sin recuadro, la capa que
  recibe el arrastre no medía nada. También se corrigió que la sombra de la
  página oscurecía el interior del recuadro.
- Licencias de Xcode (15 páginas) con recuadro: `/CropBox [48.9 349.6 556.1
  734.6]`, justo los milímetros pedidos. Quick Look y Ghostscript lo muestran
  bien; `sips` no, porque ignora el desplazamiento.
- El mismo PDF en automático: cada página queda ajustada a su texto, con 3 mm
  alrededor.

## Comparar PDF (13-dic-2026, versión 0.1.7)

Herramienta nueva y categoría nueva, «Revisar PDF»: no encajaba en las otras
cinco, porque no cambia el documento. Solo usa PDFKit y, para los escaneos,
Vision.

- **Texto.** Se reutiliza `Censura.leer`, que saca el texto de cada página
  y reconoce con Vision las que no tienen. Se parte en palabras (cualquier
  cosa entre espacios) y se normalizan comillas, guiones y acentos
  compuestos, para que no salgan como cambios.
- **Diferencias.** `difference(from:)` de Swift (Myers) sobre las palabras.
  Las posiciones quitadas y añadidas se agrupan en bloques seguidos: un bloque
  con las dos cosas es «cambiado», y con una sola, «quitado» o «añadido».
- **Dónde cortar.** Al quitar «Cláusula 6. … por escrito.» entre dos
  cláusulas, la diferencia es igual de válida como «6. … escrito. Cláusula».
  Salía así en la app. Ahora los bloques solo quitados o solo añadidos se
  desplazan dentro de lo que es igual y se quedan donde empiecen y acaben en
  final de frase.
- **Marcas.** Solo se calculan los rectángulos de las palabras que cambian,
  con `Censura.marcos` (una caja por línea). En la app van como notas
  cuadradas de PDFKit sobre una copia en memoria; el original no se toca.
- **Informe.** Un resumen hecho con Core Text y las dos versiones con las
  marcas dibujadas en una capa (`DocumentoConCapas`). Se junta todo en un
  documento nuevo: al añadir el índice a un PDF abierto desde un archivo, el
  índice no llegaba a guardarse.

### Verificado en la app

- Dos versiones de un contrato ficticio de dos páginas: 5 cambios (dos
  cifras, una cláusula quitada, una añadida y «diligencia debida» →
  «máxima diligencia» en la página 2). Al elegir el último, las dos vistas
  saltan a la página 2.
- El informe: 5 páginas, con el resumen y las marcas en su sitio. Salía la
  fecha en inglés y «1 añadidos»; corregido.

## Extraer imágenes (13-dic-2026, versión 0.1.8)

En «Convertir PDF». Sin programas externos: Quartz para leer el PDF e
ImageIO para escribir.

- **Recorrer.** Los `XObject` de los recursos de cada página (o los heredados
  del árbol de páginas), en orden de nombre, y dentro de los grupos (`Form`).
  Un mismo objeto solo se mira una vez por página.
- **Leer.** `CGPDFStreamCopyData` deshace los filtros y dice el formato: si
  es JPEG o JPEG 2000 se copian los bytes tal cual; si no, llegan los píxeles
  en crudo y se monta una `CGImage` con el ancho, el alto, los bits y el
  espacio de color del diccionario (gris, RGB, CMYK, ICC e indexado). Las
  máscaras de un bit se ven negro sobre blanco. Si hay `SMask`, se aplica
  como transparencia.
- **Repetidas.** SHA-256 de los datos, más la máscara de transparencia, el
  espacio de color y el tamaño: el logotipo de cada página sale una vez, pero
  los mismos píxeles con otra transparencia cuentan como otra imagen.
- **JPEG en CMYK.** ImageIO invierte siempre los que llevan la marca APP14 de
  Adobe, como los de Photoshop. En un PDF lo que manda es `Decode`: Quartz
  los guarda invertidos con `Decode [1 0 …]` (ImageIO acierta) y Ghostscript
  sin invertir y sin `Decode` (ImageIO falla y salen casi negros). Se invierte
  cuando la marca y `Decode` no casan. Hay prueba con los dos.
- **Si falla,** se borra la carpeta: no queda nada a medias. Si no hay
  imágenes, solo pequeñas o ninguna se puede leer, no se crea la carpeta y el
  aviso dice cuál de las tres cosas pasa.
- **El documento abierto** se mantiene vivo (`withExtendedLifetime`) hasta
  el final, porque las imágenes se leen de sus flujos después de buscarlas.

### Verificado

- Corpus: fotos de móvil (JPEG tal cual, 4032 × 3024), escaneo en gris,
  mixto, CMYK de imprenta (mismos colores que la página) y los mismos
  reescritos por Ghostscript. Todas se leen. El CMYK pasado a JPEG por
  Ghostscript da los mismos colores que sin comprimir.
- Escaneo de 1 bit, sin comprimir y en CCITT G4 (hecho con Ghostscript):
  negro y blanco donde tocan.
- En la app, con un PDF de 6 fotos: 6 JPEG en «fotos-imagenes». Una página
  que no existe avisa en naranja y desactiva el botón.
- El botón salía desactivado siempre: `try?` sobre un `Result<[Int]?, …>`
  aplana el opcional y «todas las páginas» (`nil`) parecía un error.
- No probado: JBIG2 (lo usan algunas fotocopiadoras) y JPEG 2000, que se
  copia tal cual. Si Quartz no sabe leer una imagen, sale en el recuento de
  «no se puede leer».

## Rellenar formularios (20-dic-2026, versión 0.1.9)

En «Editar PDF». Antes de escribir la herramienta se probó qué hace PDFKit al
guardar un formulario, con uno escrito a mano (texto, texto de varias líneas,
casilla, grupo de opciones, lista desplegable, una casilla ya marcada y un
campo de firma) y mirando el resultado con qpdf, Ghostscript y pdfium, el
motor de Chrome.

- **Textos y listas:** PDFKit los guarda bien. Dibuja el valor con el borde,
  respeta las varias líneas y mete la fuente, la Ñ incluida.
- **Casillas y opciones que cambian:** PDFKit las estropea. Deja un solo dibujo,
  el estado en `/Off` y el valor como texto en vez de nombre. Ghostscript las
  pinta bien, así que comprobar con él no basta; pdfium las enseña sin marcar
  y el propio PDFKit, al volver a abrir, también. Las casillas que no se tocan
  se quedan como estaban.
- **qpdf `--generate-appearances`** solo actúa con `/NeedAppearances` y dibuja
  peor que PDFKit (todo en una línea, sin borde). Descartado.

Cómo se guarda al final:

1. Copia editable: el original abierto de nuevo, con los textos y listas
   puestos por PDFKit. Si cambia alguna casilla u opción, qpdf la arregla con
   `--json-output` y `--update-from-json`: a cada widget, buscado por página y
   rectángulo, se le pone `/AS` con su nombre de «marcado» (sacado de sus
   dibujos) o `/Off`, y al campo su `/V`. Si el formulario es XFA híbrido, en
   el mismo paso se quita `/XFA`.
2. Copia aplanada: el original con todos los valores, casillas incluidas, y
   `burnInAnnotationsOption` de PDFKit. Mantiene los bordes y el texto se
   puede buscar. Aplanar el archivo que ya había pasado por qpdf perdía los
   bordes; por eso se aplana desde el original.

PDFKit no avisa cuando se escribe en un campo, así que la lista lateral se
refresca cada 0,6 s. Lo que se escribe en un campo solo se guarda al salir de
él: antes de guardar se termina la edición.

Pruebas a mano con un impreso de cita ficticio hecho con LibreOffice a partir
de un HTML (nueve campos):

- Al rellenar, la lista se actualiza sola y «Siguiente vacío» salta al DNI y
  lo marca en naranja.
- La copia editable se ve bien en pdfium con formularios y en Ghostscript, con
  la opción «tarde» y la casilla marcadas. Al volver a abrirla en la app
  aparecen los valores.
- La lista «Centro» de LibreOffice trae valor pero no dibujo: la vista de la app
  y Ghostscript la enseñaban vacía. Ahora los textos y listas con valor se
  vuelven a dibujar al abrir y al guardar (prueba
  `unValorSinDibujoSeDibujaAlGuardar`).
- El aviso contaba la opción «tarde» como vacía aunque el grupo ya tenía
  «mañana». Ahora los grupos de opciones cuentan una vez, y las casillas sin
  marcar no cuentan como vacías.
- La copia aplanada no tiene campos, pdfplumber saca todo el texto escrito y
  pdfium la dibuja igual que la editable.
- Guardar con el cursor todavía dentro de «Motivo»: el texto llega a la copia.
- Un híbrido XFA (el mismo impreso con `/XFA` añadido) enseña el aviso al
  abrir; al guardar con una casilla cambiada, la copia ya no tiene `/XFA` y la
  casilla queda marcada.
- Un PDF sin campos da el error «Este PDF no tiene campos para rellenar».

Nueve pruebas en «Rellenar formularios».

## Añadir texto (20-dic-2026, versión 0.1.10)

En «Editar PDF». Sirve para los impresos que no tienen campos y para escribir
en cualquier PDF. Usa la misma capa que Marca de agua y Firmar
(`CapaPagina`): lo añadido se dibuja en el espacio de la página tal como se
ve, ya girada, así que las páginas giradas no necesitan cuentas aparte.

Qué se puede poner: texto (tamaño, color, negrita, una o varias líneas),
marcas ✓ y ✗, imágenes PNG o JPG, recuadros, líneas, flechas y «tapar en
blanco». El texto se dibuja con Core Text y en el PDF queda como texto de
verdad, con Helvetica incrustada: pdfplumber lo saca con tildes y Ñ.

Las imágenes JPG y PNG derechas se guardan con sus bytes tal cual. Si la foto
trae una orientación EXIF distinta de la normal (las del móvil), se dibuja
otra vez derecha en PNG antes de ponerla.

Antes de escribir la pantalla se probó el motor solo, con una muestra que
llevaba todo en una página normal y en otra girada: pdfium y Ghostscript la
dibujaban igual y qpdf no veía errores. La flecha no salía: un `CGRect` con
ancho o alto negativo devuelve `maxX` y `maxY` ya ordenados, y la punta caía
donde no era. Ahora las líneas usan su origen más su tamaño (`desde` y
`hasta`), y una prueba dibuja una línea al revés y mira su punto medio.

Pruebas a mano con un impreso de autorización ficticio, hecho con
LibreOffice y sin ningún campo:

- Al hacer clic aparecía el recuadro para escribir, pero lo tecleado no
  llegaba. Había dos causas. La página y el editor se peleaban por el foco, y
  el editor estaba movido con `offset`, que mueve el dibujo pero no la zona
  que recibe los clics: el clic caía en la página y cerraba la edición. Ahora
  el editor se coloca con `position` y un clic dentro del texto que se está
  escribiendo no llega a la página.
- Esc dentro del texto no lo terminaba (en `TextEditor` no llega como
  `onExitCommand`); ahora lo recoge la página.
- Después de elegir una imagen en el panel de abrir, las flechas del teclado
  y la tecla de borrar dejaban de responder: el foco real se había ido,
  aunque la vista seguía creyendo que lo tenía. Cada clic en la página lo
  vuelve a pedir. La tecla de borrar llega como orden y no como pulsación, así
  que también se recoge con `onDeleteCommand`.
- Nombre, DNI, teléfono, dos líneas de observaciones, una marca, una flecha y
  un sello en PNG con transparencia. Mover con el ratón y con mayúsculas y
  flecha, borrar el DNI con la tecla de borrar y recuperarlo con ⌘Z
  funcionan.
- Un recuadro rojo alrededor de las observaciones y «Tapar en blanco» sobre
  «Medicación». Al guardar sale el aviso de que lo tapado sigue en el
  archivo, y es verdad: no se ve en pdfium, pero pdfplumber saca la palabra.
- La copia `-editado` se ve igual en la app, en pdfium y en Ghostscript, y
  pdfplumber saca todo el texto escrito. `qpdf --check` da el aviso «object
  has offset 0» en tres objetos. Sale igual al dibujar cualquier capa sobre
  este PDF de LibreOffice con un `PDFPage` propio y no al guardarlo con
  PDFKit sin capa, así que viene de PDFKit y seguramente sale también con
  Marca de agua y Firmar (no se ha mirado); qpdf y los visores lo leen bien.
- ⌘Z mientras se escribe no deshacía nada útil y dejaba el botón Deshacer
  compitiendo con el editor. Ahora el botón se apaga mientras se escribe; al
  terminar el texto, ⌘Z lo quita entero.
- Un PDF de dos páginas con la segunda girada 90°: el texto y el sello caen
  donde se pusieron, el texto estrechado desde su asa se parte en dos líneas,
  el sello agrandado desde una esquina no se deforma y elegir un texto de la
  lista salta a su página. Guardar con el teléfono todavía a medio escribir
  lo lleva a la copia.

Siete pruebas en «Añadir texto».

## Limpiar datos ocultos (20-dic-2026, versión 0.1.11)

En «Seguridad PDF». Lee y limpia con qpdf, sin PDFKit para escribir: PDFKit
al guardar mezcla lo que quiere conservar y no deja quitar cosas sueltas.

Para leer, `qpdf --json-output` da todos los objetos del archivo. De ahí salen
la información del documento, los árboles de nombres (adjuntos y JavaScript
con nombre), las anotaciones de cada página y, recorriendo todos los objetos,
cada `/Metadata`, `/PieceInfo`, `/AA` y acción de JavaScript o de abrir un
programa. El autor y el programa del XMP se sacan del flujo con
`--show-object … --filtered-stream-data`. Las versiones anteriores se cuentan
por los `startxref` del archivo, menos uno si está linealizado (esos traen
dos sin ser una versión anterior).

Para limpiar se escribe un parche con solo los objetos que cambian y se pasa
a `qpdf --update-from-json`. Lo que se comprobó antes de escribir el motor:

- Un flujo enviado solo con su diccionario conserva sus datos.
- Un tráiler sin `/Info` quita la información entera. `--remove-info` deja
  `/ModDate`, así que no se usa.
- qpdf escribe el archivo de nuevo: desaparecen las versiones anteriores y los
  objetos a los que ya no apunta nada, como el texto viejo de una página.

Las ventanitas de los comentarios (`/Popup`) se quitan con su comentario. Si
se quedaran, su `/Parent` seguiría apuntando al comentario y qpdf lo
conservaría dentro del archivo.

Eso mismo pasaba por otros caminos, y lo encontró una revisión antes de dar
la herramienta por acabada. La estructura de accesibilidad de un PDF
etiquetado nombra cada anotación, y `/AF` lista los archivos asociados. Al
soltar un comentario de la página, esos caminos lo mantenían dentro, y la
comprobación final no lo veía porque lee lo mismo que lee la herramienta: por
las páginas y el catálogo. Una prueba con esa estructura dejaba «revision»,
«foto.jpg» y el contenido del adjunto en la copia. Ahora hay dos arreglos,
y cada uno por separado hace fallar esa prueba si se quita el otro:

- Lo que se suelta y ya no se alcanza desde el tráiler por un camino normal
  (sin contar `/Parent`, `/P`, `/IRT`, `/Pg` ni la estructura) se deja en
  nulo. Lo que se comparte con lo que se queda, como una fuente, se sigue
  alcanzando y no se toca. `/AF` se quita con los adjuntos.
- La comprobación final mira además todos los objetos de la copia, se llegue
  a ellos o no desde las páginas.

La misma revisión señaló que «lo que se ve no cambia» era falso: un
resaltado, un sello o una firma dibujada en Vista Previa son comentarios y
se ven. La pantalla ahora lo dice y nombra la clase de cada uno («1 nota y 1
resaltado»). Y un PDF con contraseña solo para los permisos se abre sin
pedir nada: se limpia bien y la copia conserva los límites (hay prueba).

Pruebas con un PDF escrito byte a byte que lleva todo: información, XMP, un
comentario con su ventanita, un enlace, un campo con «Pepe», un adjunto en el
documento y otro en la página, JavaScript al abrir y en `/AA`, datos del
programa, una miniatura, un marcador y una versión anterior de la página con
«Dato secreto antiguo». Para buscar restos en la copia se descomprime antes
con `qpdf --qdf`; si no, un flujo comprimido escondería el texto y la prueba
pasaría sin mirar nada.

### Verificado en la app

- El PDF de prueba: la lista sale con todo y la versión anterior. Con
  «Información del documento» desmarcada, la copia conserva título y autor y
  no tiene nada más: ni «secreto», ni el JavaScript, ni el adjunto, ni el XMP
  (buscado en la copia descomprimida). El texto que se ve sigue.
- El impreso ficticio de LibreOffice con una nota y un resaltado puestos con
  PDFKit, como hace Vista Previa: salen la información (autor, LibreOffice,
  fecha), el XMP, «2 comentarios en la página 1: 1 nota y 1 resaltado» y los
  marcadores, sin marcar.
  En la copia no hay metadatos ni rastro de la nota ni de LibreOffice, el
  texto que saca pdfplumber es igual al del original, los marcadores siguen y
  `qpdf --check` no da avisos.
- Dos textos que se corrigieron al verlos: «1 comentario en la página 1: 1» y
  el mensaje final con los nombres en minúsculas («descripción xmp»). Ahora
  dice «Quitado: la información del documento, la descripción XMP y los
  comentarios».

Nueve pruebas en «Limpiar datos ocultos».

## Varias páginas por hoja (23-dic-2026, versión 0.1.12)

En «Ordenar PDF». Primero se calcula un plan (tamaño de la hoja, casillas y
qué página va en cada una) sin tocar ningún PDF, y luego se dibuja con
`PDFPage.draw` en un contexto PDF de Quartz. La vista previa dibuja el mismo
plan en una imagen, así que lo que se ve es lo que se guarda. La pantalla es
la misma de Marca de agua y Numerar (`VistaSello`).

La orientación automática prueba las dos hojas y las rejillas posibles (2×3 y
3×2 para seis) y se queda con la que deja más grande la primera página.

Para el folleto se completa hasta un múltiplo de cuatro. Las caras pares
llevan (última, primera) y las impares (primera, última), avanzando hacia el
centro.

La comprobación final busca una palabra de cada página dentro de su casilla.
La primera versión tenía dos fallos, vistos antes de probarla a mano:

- Tomaba la primera palabra de la página aunque quedara fuera del recorte. En
  un PDF pasado por «Recortar PDF» habría rechazado copias buenas. Ahora usa
  la primera palabra que se ve.
- Buscaba en el documento entero por cada página, cada vez más lento en
  documentos largos. Ahora busca solo en la hoja.

Con el corpus, a 4 por hoja y en folleto: las copias pesan lo mismo que los
originales (las fotos de 34 MB siguen en 34 MB) y tardan menos de 1,5 s. El
PDF dañado se rechaza. El texto invisible del OCR también pasa a la copia.

### Verificado en la app

- Una guía ficticia de seis páginas, con la 3 apaisada, la 5 girada 90° y un
  resaltado en la 2. La vista previa cambia con las opciones y se pueden
  recorrer las hojas; el resaltado se ve.
- Folleto: «6 páginas en 4 caras (2 hojas de papel)», en el orden blanco-1,
  2-blanco, 6-3 y 4-5. Con 4 por hoja: «6 páginas en 2 hojas».
- Las dos copias se ven bien en Ghostscript, pdfplumber saca cada título en su
  sitio y `qpdf --check` no da avisos.
- Queda sin probar imprimir y doblar un folleto de verdad.

Nueve pruebas en «Varias páginas por hoja».

### Un programa externo que no terminaba

Al pasar todas las pruebas, la de cancelar Office a PDF se quedó parada más
de nueve minutos. Al cancelar se le pide a LibreOffice que termine (SIGTERM);
si le llega mientras arranca, se bloquea en su propio manejador de la señal y
no termina nunca. La app se habría quedado esperando con él, y el límite de
tiempo por archivo tampoco servía porque corta de la misma forma. El fallo
venía de antes. Ahora, si el programa sigue vivo a los dos segundos, se corta
a la fuerza (SIGKILL). Vale para todos los programas externos, y hay una
prueba con uno que no hace caso a la petición.

## Cambiar tamaño de página (23-dic-2026, versión 0.1.13)

En «Editar PDF». Se cambia el PDF por dentro con el JSON de qpdf, como en
«Limpiar datos ocultos»: al contenido de cada página se le pone delante un
trozo que lo escala y lo coloca, y detrás otro que lo cierra. El contenido
original queda igual.

Con eso no basta, porque hay cosas que el PDF mide desde la esquina de la
página y no siguen a esa escala. Se mueven aparte:

- Notas, enlaces y campos: su caja, sus puntos, el grosor del borde y el tamaño
  de letra.
- Destinos de enlaces, marcadores y nombres («página 3, a esta altura»).
- Degradados y tramas de la página. En un experimento previo, sin este paso
  salían con otro color y otro tamaño. Se copian, porque otra página puede
  usar los mismos.

También cuentan el giro, la caja de recorte, un origen distinto de cero, la
unidad propia de la página (`/UserUnit`) y lo que hereda de su carpeta.

### Cómo se ha comprobado

- La prueba principal usa un PDF de seis páginas escrito a mano, cada una con
  un caso raro. Compara por píxeles la copia con el original colocado en su
  sitio, sin usar la comprobación de la app, que solo mira texto y notas. Si se
  quita el arreglo de los degradados, da 11 fallos.
- Con el corpus, a A5 y a Carta con margen: las copias pesan lo mismo, tardan
  menos de 0,2 s y `qpdf --check` no da avisos. Las de A5 se ven igual en
  Ghostscript. El PDF dañado se rechaza.
- En la app, con un PDF ficticio de tamaños mezclados: guardado en A4, las seis
  páginas tienen todo su texto y el enlace, el campo y el resaltado están en su
  sitio. «Dejarlo a su tamaño» avisa de las tres páginas que se cortan.
- La firma digital se ha probado con un PDF de prueba que tiene el campo
  firmado, sin una firma auténtica.

### Una prueba que fallaba a veces

Dos pruebas de «Office a PDF» comprueban que no quede ningún LibreOffice en
marcha, y contaban cualquier proceso con «pdfmac-office-» en su línea de
órdenes. Fallaron dos veces (una al cerrar la 0.1.12) porque la orden que
lanzaba las pruebas llevaba ese texto. La app estaba bien. Ahora cuentan solo
los procesos de `soffice`.

Siete pruebas en «Cambiar tamaño de página».

## Editar marcadores (24-dic-2026, versión 0.1.14)

En «Editar PDF». Crea o cambia el índice de la barra lateral.

### Decisiones

- El índice se maneja como una lista plana con niveles, y lo que cuelga de un
  marcador son los que le siguen con un nivel mayor. Así subir, meter, sacar o
  arrastrar son cambios de una lista, y deshacer es volver a la lista anterior.
- Se guarda con qpdf (`--update-from-json`) porque PDFKit no guarda los
  marcadores creados desde código. Cada marcador que ya existía conserva su
  objeto y solo se cambian sus enlaces con los vecinos.
- Al llevar a otra página un marcador que tenía una acción se quita la acción.
  Con las dos cosas, cada lector podría ir a un sitio.
- La propuesta usa la detección de títulos de «PDF a Markdown». Para eso la
  lectura de páginas ha salido a una función aparte (`leerPaginas`).

### Errores encontrados al probar a mano

- Al elegir un marcador, la barra de botones subía y se pulsaba otra cosa. La
  zona de abajo tiene ahora una altura fija.
- Con un PDF sin marcadores la pantalla se encogía al centro de la ventana.
- Al abrir otro PDF se perdían los cambios sin avisar. Ahora pregunta.

### Cómo se ha comprobado

- Con PDF escritos a mano: tres niveles, tildes y emojis, destinos con nombre,
  una web, otro archivo, páginas giradas y recortadas, y un índice que da
  vueltas. PDFKit lee lo mismo que la app.
- Con índices hechos por LibreOffice y Ghostscript: al renombrar un marcador,
  pypdfium2 ve ese único cambio en la lista y las páginas idénticas.
- Con el corpus: `qpdf --check` sin avisos y el PDF dañado, rechazado.
- La propuesta, con un documento de texto y con el mismo escaneado.
- En la app: proponer, cancelar con un escaneo de 60 páginas, arrastrar, borrar,
  deshacer, el aviso de firma y guardar.
- ⌘Z y ⇧⌘Z se han probado en la app con la lista. Con el cursor en el título,
  ⌘Z solo se ha probado en un programa mínimo con el mismo campo y el mismo
  botón: deshace de una vez todo lo escrito seguido.

qpdf renumera los objetos al guardar. Una prueba buscaba los marcadores con los
números del original y pasaba sin comprobar nada; ahora los busca en la copia.

Doce pruebas en «Editar marcadores».

## Extraer tablas (24-dic-2026, versión 0.1.15)

Pasa las tablas de un PDF a Excel o CSV. La lectura de la página es la misma de
«PDF a Markdown»; lo nuevo es todo lo que viene después.

### Decisiones

- El `.xlsx` lo escribe la propia app: un ZIP sin comprimir con unos pocos XML.
  Así no hay que instalar nada. Al guardar se vuelve a leer y se compara.
- Cada trozo de tabla se guarda por separado, con su página. Unir o separar
  páginas solo cambia cómo se enseñan, y las correcciones no se pierden.
- Números y fechas se deciden mirando la columna entera, no celda a celda. Un
  solo `00123` hace que toda la columna sea de códigos.
- Dos tablas de páginas seguidas con las mismas columnas no se unen si la
  segunda trae otra cabecera sobre columnas que en la primera eran números.

### Lectura de tablas escaneadas

Vision dejaba en blanco celdas con una sola cifra, sin avisar. Ahora se busca
tinta en las celdas vacías y se vuelven a leer. Con el recorte suelto acertaba
34 de 38; repitiéndolo tres veces seguidas en la misma imagen, 38 de 38. Lo que
sale así se marca siempre como dudoso.

Las cabeceras combinadas se partían («Primer sem» y «estre»). Se juntan si Vision
da la celda como combinada o si el corte cae en medio de una palabra. Las dos
mejoras valen también para «PDF a Markdown».

### Páginas tumbadas

Apareció en la prueba a mano: con la página girada, la tabla salía como una
rejilla de 2 × 2 con todo mezclado y sin ningún aviso. Ahora se mira hacia dónde
se lee el texto (por la posición de las letras o, en un escaneo, por la
inclinación de las líneas que da Vision) y se gira la página antes de analizarla.
Hace falta que tres cuartas partes del texto vayan en la misma dirección, para
que un sello en vertical no la tumbe. «Editar marcadores» usa la misma lectura
sin enderezar, porque sus destinos van en la página tal como se ve.

### Cómo se ha comprobado

- Una tabla de 60 filas en tres páginas, en texto y escaneada. En texto coincide
  entera. En el escaneo todas las cifras están bien y fallan dos tildes
  («Articulo»).
- Los Excel, con `unzip -t`, openpyxl, LibreOffice y la Vista rápida.
- Con el corpus, que no tiene tablas: no se inventa ninguna y el PDF dañado se
  rechaza.
- Con tres tablas sin líneas verticales: se encuentran, pero dos seguidas salen
  juntas en una sola.

### Prueba a mano

Lista, marca sobre la página, corregir, unir y separar sin perder correcciones,
«Decimales», cancelar un escaneo de 60 páginas, aviso de cambios sin guardar y
los tres formatos. Además de las páginas tumbadas, aparecieron tres fallos, ya
corregidos:

- Al pasar de página, las celdas se quedaban en la primera fila. Ahora van a la
  primera de esa página.
- En una tabla de 900 filas, cada letra costaba 1,3 s, porque se volvían a
  interpretar todas las celdas. Ahora se recuerda lo ya leído: 0,07 s.
- Con la ventana al mínimo, el botón de guardar quedaba cortado.


La prueba que abre el corpus se quedó parada: el proceso esperaba al abrir un
archivo de Documentos, seguramente por el permiso que pide macOS, con la pantalla
bloqueada. Con el Mac desbloqueado pasan las 247 en la carpeta normal.

Diecisiete pruebas en «Extraer tablas».

## PDF a Word (24-dic-2026, versión 0.1.16)

Pasa un PDF a un `.docx` cómodo de editar. Aprovecha la lectura de «PDF a
Markdown», la unión de tablas de «Extraer tablas» y el ZIP que ya escribía los
Excel. Sin nada que instalar.

### Decisiones

- **Documento seguido, no copia de la página.** Otros conversores ponen cada
  línea en una caja para que se parezca, y luego no hay quien lo edite.
- **Letras en vez de Markdown.** Los bloques guardan ahora sus letras con estilo,
  además del texto en Markdown, para no tener que deshacer las marcas.
- **Saltos de línea.** Un salto es del autor si la primera palabra de la línea
  siguiente cabía en la anterior. Así una dirección conserva sus líneas y un
  párrafo no.
- **Imágenes.** `LectorDibujos` recorre lo que dibuja la página y anota dónde cae
  cada imagen y cómo está recortada. Si está derecha y entera, se copian sus
  bytes; si no, se copia ese trozo de página.
- **Gráficos con líneas.** Se juntan los trazos cercanos. Es un gráfico si tiene
  curvas o tres barras y no lleva párrafos dentro.
- **Archivo estricto.** Word rechaza lo que otros programas perdonan: los
  elementos van en el orden del formato, los enlaces raros se quedan como texto y
  siempre hay un párrafo detrás de una tabla.

### La negrita que faltaba

En un PDF de LibreOffice toda la negrita se perdía. PDFKit cambia por Helvetica
las fuentes que no están instaladas en el Mac, y con ella se van la negrita y la
cursiva. Ahora se lee del PDF con qué fuente empieza cada tramo de texto. También
mejora «PDF a Markdown», que tenía el mismo fallo.

### Cómo se ha comprobado

- PDF ficticios con celdas combinadas, una tabla de 70 filas en cuatro páginas,
  dos columnas, foto girada, foto recortada, gráfico, página apaisada y escaneo:
  de PDF a Word y, con LibreOffice, otra vez a PDF, puestos lado a lado.
- El corpus: una carpeta de fotos de 35 MB tarda menos de dos segundos y pesa lo
  mismo; el PDF dañado se rechaza.
- Todos los `.docx`, con los esquemas oficiales del formato.
- TextEdit abre el texto, las tablas y la negrita. No aplica los estilos de los
  títulos, cambia la numeración por puntos y no enseña las imágenes. En Vista
  Rápida y LibreOffice sale todo.
- No se ha abierto con Microsoft Word.

### Errores encontrados al probar a mano

- Al convertir por segunda vez se cerraba la app. `QLPreviewView` se cierra sola
  cuando sale de la ventana, y cerrarla otra vez aborta el programa. Ahora solo la
  cierra la pantalla, una vez, y hay una prueba que lo reproduce.
- Vista Rápida no dibujaba los bordes de las tablas, porque no lee los del estilo.
  Ahora van también en cada tabla.

Veinte pruebas nuevas.

## Diseño nuevo (24-dic-2026, versión 0.1.17)

Se han aplicado las guías de Apple para macOS 27: *Adopting Liquid Glass*, las
páginas de barras de herramientas, barras laterales y materiales de las *Human
Interface Guidelines*, y las sesiones 269 y 289 de la WWDC26. Lo que hace cada
herramienta no cambia.

### Decisiones

- **Barra lateral en vez de la cápsula.** Es la pieza del sistema para esto y toma
  sola el cristal, la selección y el color de acento. El título de la ventana es la
  categoría elegida.
- **Oculta dentro de una herramienta.** Ahí tampoco sale el botón de mostrarla: con
  la ventana al mínimo, «Añadir texto» se recortaba por los lados. Al volver queda
  como estaba.
- **Buscador.** Mira nombre, descripción y categoría. Van primero las que tienen lo
  buscado en el nombre.
- **Botón principal arriba a la derecha**, uno por pantalla y destacado, con el
  mismo atajo de antes (Return o ⌘S). Tiene prioridad para no acabar en el menú de
  los que no caben. Lo pone `.accionPrincipal`.
- **Abajo, solo lo que está pasando.** `BarraEstado` enseña el progreso o el
  resultado, y sin nada que contar no ocupa sitio.
- **Cristal donde flota algo.** Las tarjetas son contenido, así que llevan un relleno
  normal.
- **Idioma.** El proyecto declara el español como idioma: los textos que pone el
  sistema, como los del panel de abrir, salían en inglés.

### Icono

Fondo, dos hojas de atrás, hoja con la esquina doblada y letras, cada cosa en un
SVG sin sombras ni brillos: los pone el sistema. Las letras llevan el blanco fijado
también para el modo oscuro, porque allí el sistema las teñía de rojo y no se leían.
Las variantes se exportan sin abrir Icon Composer:

```sh
"/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool" \
  PDFMac/IconoApp.icon --export-image --output-file icono.png \
  --platform macOS --rendition Dark --width 512 --height 512 --scale 1
```

### Cómo se ha comprobado

- Las 29 herramientas a 720 × 480, en claro y en oscuro, casi todas con un archivo
  cargado. Para las fotos se usó una copia del proyecto que abría sola cada pantalla.
- A mano: buscar y abrir con Return, numerar y poner la marca con Return, guardar
  tablas con ⌘S, volver con «Atrás» y ocultar la barra.
- Las capturas del README son nuevas y con documentos ficticios.
- No se ha mirado con «Reducir transparencia» ni «Aumentar contraste», que son
  ajustes de todo el Mac.

### Errores encontrados al probar

- En «Comprimir», con el panel de análisis abierto y la ventana al mínimo, los
  ajustes personalizados se salían por los lados.
- «Unir PDF» decía «1 archivos».
- Una vez, con seis copias de la app comprimiendo a la vez, «Comprimir» volvió sola a
  la pantalla principal. No se ha podido repetir y la causa no está confirmada. Se
  sospecha de la lista de la barra lateral, así que ahora no puede cerrar una
  herramienta mientras está oculta.
- Un PDF hecho con LibreOffice llevaba mal su propio texto: se veía «12345678Z» y
  dentro ponía «1234538Z». «Censurar» no lo detectó, y otro lector lee lo mismo. Por
  eso hay que repasar siempre las páginas antes de guardar.

Dos pruebas nuevas: el buscador y que existan todos los símbolos.

## Procesar varios PDF (24-dic-2026, versión 0.1.18)

Herramienta nueva en «Optimizar PDF» (`Lotes.swift` y `VistaLotes.swift`). No hace
nada por su cuenta: llama a los motores de OCR, Comprimir, Limpiar y PDF/A.

### Decisiones

- **Orden fijo:** OCR, comprimir, limpiar, PDF/A. El OCR necesita la imagen sin
  reducir, Ghostscript vuelve a escribir datos del documento y PDF/A tiene que ser lo
  último.
- **Cada paso en una carpeta temporal** y con el nombre original, que es el que sale en
  los errores. Solo se coloca el resultado final.
- **De uno en uno.** Ghostscript y Vision ya usan varios núcleos.
- **Una copia por archivo, aunque no cambie nada**, para que la carpeta de destino
  quede completa.
- **Comparar con el original.** Texto, enlaces, notas, marcadores y campos. Lo que
  reconoce el OCR también cuenta: si se pierde al comprimir, se avisa.
- Mientras trabaja, la app pide al Mac que no se duerma por inactividad.

### Errores encontrados al probar

- **PDF/A perdía los enlaces.** Ghostscript, en modo PDF/A, quita los que no llevan la
  marca «se imprime», y LibreOffice no la pone. Pasaba también en «Convertir a PDF/A»
  desde la primera versión, sin avisar. Ahora qpdf la añade antes de convertir, solo
  a los enlaces visibles.
- **Los formularios se aplanan** con Ghostscript, al comprimir y al pasar a PDF/A. En
  los lotes se avisa; en las herramientas sueltas está pendiente.
- La comparación de texto contaba como letra perdida el U+FFFC, que PDFKit pone en el
  sitio de una imagen. Ya no.
- Aceptando la carpeta que propone el panel, las copias caían entre los originales y la
  siguiente tanda las habría vuelto a procesar. Ahora van a una carpeta con
  `-procesado` y, al recorrer carpetas, las copias se saltan.
- En la lista, los avisos quedaban cortados. Ahora van en su propia línea.
- PDFKit no guarda el índice que se le asigna con `outlineRoot`: el PDF de prueba con
  marcadores se crea con Quartz.

### Cómo se ha comprobado

- Doce pruebas nuevas. La principal encadena las cuatro tareas sobre un escaneo y
  comprueba que el texto reconocido sigue ahí, que veraPDF lo da por bueno y que el
  autor no vuelve a aparecer. Otra pasa 50 PDF seguidos.
- A mano, con una carpeta ficticia de ocho PDF, uno dañado y otro con contraseña:
  tanda completa, cancelar con Escape, quitar las subcarpetas y guardar el informe.
  Después, en la app de verdad: elegir la carpeta en el panel, quitar un archivo y
  aceptar el destino propuesto. Arrastrar carpetas a la ventana no se ha probado.
- La acción de accesibilidad «cancelar» sobre el botón Cancelar cancela y además sale
  de la herramienta, como «Atrás». Con la tecla Escape no pasa. No se ha probado con
  VoiceOver.

## Avisos en Comprimir y en PDF/A (24-dic-2026, versión 0.1.19)

Cierra lo que quedó pendiente en la 0.1.18: las dos herramientas sueltas dejaban los
formularios sin poder rellenarse y no lo decían.

- La comparación de los lotes pasa a `Perdidas.swift` y la usan las tres. Por eso, además
  de los formularios, ahora avisan de enlaces, notas, marcadores, firma digital y
  contraseña de permisos.
- Se compara después de guardar y fuera del hilo principal. La copia se guarda igual:
  lo escrito en el formulario se ve, y puede ser justo lo que se quiere.
- PDF/A ya avisaba del texto perdido, con su porcentaje; ese aviso no se repite.
- Ghostscript sigue aplanando los formularios. No se ha buscado otra forma de comprimir
  sin perder los campos.
- Dos pruebas nuevas y otra ampliada. Una comprime un PDF de macOS, con texto y una foto,
  y comprueba que no salen avisos falsos (Pantalla, Impresión y Personalizado en gris).
- A mano, con un formulario y dos PDF normales
  ficticios, en claro y con la ventana al mínimo: solo se marca el formulario.

## Icono nuevo (24-dic-2026, versión 0.1.19)

Sustituye al de la 0.1.17, que era rojo sobre rojo, casi no tenía profundidad y llevaba
un «PDF» que no se leía en pequeño ni en el modo teñido oscuro.

Ahora son una hoja blanca y otra de cristal delante, con la esquina doblada, sobre rojo.
Sigue la guía de iconos de Apple: pocas formas, grandes y superpuestas, sin texto que no
haga falta y con los brillos, las sombras y el desenfoque puestos por el sistema.

- **Capas:** `1-hoja`, `2-cristal` y `3-doblez`, numeradas de atrás adelante, en dos
  grupos. El fondo es un degradado de Icon Composer.
- **Oscuro:** fondo gris casi negro y hojas rojas. En transparente y teñido, hojas
  blancas para que el sistema les dé el color.
- **Refracción:** probada y descartada. Con fuerza media o alta deja manchas en la hoja, y
  suave no se nota. En `icon.json` se escribe
  `"refractivity": {"enabled": true, "strength": 0.5, "depth": 0.5}`; si se ponen las
  claves sueltas, no da error, pero tampoco hace nada.
- Se compararon tres finalistas con el anterior, dos de ellos con «PDF». Se eligió el que
  no lleva letras.
- Comprobado con `ictool` en los seis modos y a 128, 64, 32 y 16 puntos, y en la app
  compilada, en claro. No se ha cambiado el estilo de iconos del Mac para verlo en el Dock.

## Subrayar y comentar (24-dic-2026, versión 0.1.20)

Herramienta nueva en «Revisar PDF» (`Anotaciones.swift` y `VistaAnotar.swift`). La
pantalla trabaja con una lista de marcas; al guardar se abre otra vez el original, se le
aplica la lista, se escribe aparte y se vuelve a leer antes de dejarlo en su sitio.

Antes de hacer la pantalla se comprobó que PDFKit, al guardar marcas, conserva
formularios, enlaces, marcadores, metadatos y la estructura del documento. Ghostscript
dibuja las marcas igual, con el texto a la vista debajo del resaltado. Lo que hubo que
resolver:

- **Páginas giradas.** Si las cuatro esquinas de una marca no van en el orden en que se
  lee, PDFKit dibuja un lazo en vez de un rectángulo. Se ordenan según se ve la página. El
  texto tumbado se subraya por el pie de sus letras.
- **Permisos.** Si el dueño no deja comentar, PDFKit no pone la marca, no da error y dice
  que ha guardado bien. Ahora se mira al abrir.
- **Texto anterior.** Las marcas de Acrobat llevan el comentario dos veces, una con
  formato (`/RC`). Al editarlo se quita esa, que conservaría lo de antes.
- **Respuestas.** PDFKit no dice a qué marca contesta cada una: se lee de la página.
  Borrar una marca se lleva sus respuestas y su ventanita.
- **Ventanitas de PDFKit.** Si una marca tiene comentario, el visor saca un globo donde
  se puede escribir sin que la app se entere. Quitarlo no basta, porque lo vuelve a crear:
  el documento de pantalla no lleva los comentarios.
- **El visor no puede ser su propio delegado:** PDFKit se llama a sí mismo hasta caerse.
  Lo encontró la prueba a mano, no las automáticas.

Diecisiete pruebas nuevas. Las de páginas giradas y recortadas miran los píxeles, y se
comprobó que fallan si se cambia el orden de las esquinas.

## Firmar con certificado (24-dic-2026, versión 0.1.21)

Herramienta nueva en «Seguridad PDF» (`Certificados.swift`, `ActualizacionPDF.swift`,
`FirmaDigital.swift`, `ComprobarFirmas.swift` y `VistaCertificado.swift`).

- **Formato.** `CMSEncoder`, de macOS, no pone la huella del certificado que pide PAdES
  (`signing-certificate-v2`), así que la firma se monta a mano en DER y macOS solo usa la
  clave. PAdES pide que la hora vaya en el PDF y no dentro de la firma.
- **Añadir sin reescribir.** PDFKit y qpdf escriben el archivo entero de nuevo, y eso
  rompe las firmas anteriores. Lo nuevo se escribe detrás, con un índice de la misma
  clase que tenía el PDF (tabla u objeto). qpdf solo se usa para leer.
- **Comprobación.** Se exige que la firma cubra todo menos su propio hueco. Lo cambiado y
  lo añadido después se cuentan por separado: un PDF firmado dos veces no está alterado.
  macOS comprueba la confianza con la descarga de internet desactivada.
- **PDFKit y los recuadros.** En páginas cuyo recorte no empieza en el origen no pinta los
  campos de firma, pero sí un sello igual en el mismo sitio. Arreglarlo obligaría a tocar
  el contenido de la página, y otros lectores avisarían de cambios. La app lo dice al guardar. En páginas
  giradas 180 y 270 grados pasa solo al dibujar la página en una imagen, como hace la
  vista previa de la app; en el visor de PDFKit se ve bien.
- **Segunda firma.** El recuadro empezaba encima del anterior; ahora busca un hueco.

Los certificados de las pruebas son inventados, se crean cada vez y no salen de la
memoria. Aparte se probó una vez con una clave en un llavero temporal. No se ha usado
ningún certificado real. Poppler (`pdfsig`) se usó a mano como validador ajeno; las
pruebas automáticas usan el OpenSSL que trae macOS. También se firmó con `pdfsig`, en
sus dos formatos: la app reconoce esas firmas y firmar encima no las estropea.

Catorce pruebas nuevas: un byte cambiado, dos firmas, certificados caducados o para otra
cosa, páginas giradas y recortadas, formularios, y PDF protegidos o dañados.

## Crear formularios (25-dic-2026, versión 0.1.22)

Herramienta nueva en «Editar PDF» (`CreadorFormularios.swift`, `EdicionCampos.swift`,
`BuscadorHuecos.swift` y `VistaCrearFormulario.swift`).

- **Escribir los campos.** PDFKit estropea las casillas y las opciones al guardar, así
  que los campos y sus dibujos se escriben a mano, con el mismo código que añade la firma
  al final del archivo. Esa parte se ha sacado de `FirmaDigital.swift` para compartirla.
- **Corregir después.** Cada campo lleva una marca propia (`/PMACCampo`). Sobrevive a que
  PDFKit reescriba el archivo al rellenarlo. Un campo cambiado se escribe de nuevo y vacío.
- **Cuadraditos.** PDFKit da mal el sitio de los «☐» cuando van en otra fuente que el
  resto del renglón, que es lo que hace LibreOffice. Por eso se buscan en la imagen de la
  página: un cuadrado de 6 a 20 puntos, con los cuatro lados rectos y vacío por dentro.
- **Nombres repetidos.** Dos campos con el mismo nombre serían uno solo en el PDF y se
  copiarían el texto, así que el segundo se guarda como «Fecha 2» y la app lo avisa.
- **Asas.** En una casilla la tapaban entera; en los campos pequeños van por fuera.

Comprobado con el motor de Chrome (pdfium), manejado con ratón y teclado simulados, en
páginas giradas y recortadas: eñes, varias líneas, casillas, opciones y listas. Poppler y
Ghostscript enseñan lo mismo. A mano en la app, con un cuestionario ficticio hecho en
LibreOffice: buscar huecos, dibujar, mover, estirar, renombrar, duplicar, borrar,
deshacer, guardar y volver a abrir. También con un PDF de seis páginas giradas y
recortadas: cambiar de página, mover con las flechas y repetir un campo en todas. Solo lo
cubren las pruebas automáticas, sin verlo en la ventana: el menú «Alinear», elegir entre
una página y todo el documento al buscar huecos, los campos ajenos en gris y la pregunta
al guardar un PDF firmado. Sin probar en Acrobat.

Al rellenar con la propia app salieron dos defectos de PDFKit que ya estaban en «Rellenar
formularios»:

- Guarda la letra incrustada sin su longitud (`/Length`) siempre que se escribe un texto.
  Con casillas no se notaba, porque qpdf reescribe el archivo. Ahora se reescribe siempre.
- En páginas giradas escribe los textos tumbados. Queda sin arreglar; la herramienta nueva
  lo avisa.

Dieciséis pruebas nuevas, una de ellas en la firma: poner campos en un PDF firmado conserva
la firma.

## Textos en páginas giradas (25-dic-2026, versión 0.1.23)

«Rellenar formularios» escribía los textos y las listas de lado en las páginas con giro de
90 y 270 grados, y boca abajo en las de 180. PDFKit dibuja el campo sin mirar ni el giro de
la página ni el del campo (`/MK /R`).

- **Arreglo.** Antes de escribir se le da a PDFKit el campo con el ancho y el alto que
  tiene a la vista. Después qpdf devuelve el recuadro (`/Rect`) a su sitio y gira el dibujo
  con `/Matrix`. También anota el giro en `/MK /R`, por si otro programa lo redibuja.
- **Sitio provisional.** Mientras tanto cada campo está en un sitio que no comparte con
  ningún otro, para encontrarlo sin dudas al volver. Si falta alguno, no se guarda nada.
- **El dibujo anterior.** PDFKit lo pone de fondo y, al cambiar las medidas, deformaba el
  borde. Lo encontraron las pruebas. Se quita antes, y PDFKit dibuja el borde de nuevo.
- **Aplanar.** Si PDFKit aplana un campo lo redibuja y lo vuelve a tumbar. Los textos
  girados se convierten antes en sellos, que respeta, y lo demás se aplana como siempre.
  `--flatten-annotations` de qpdf también servía, pero cambiaba el camino de las casillas.
- **Sin qpdf** no se guardan textos en páginas giradas: la app lo explica.
- **Campos que no dicen su giro.** También salen derechos, salvo si a la vista son más
  altos que anchos. Eso pasa cuando un impreso normal se gira entero después: derecho, el
  texto se cortaba, así que sigue el sentido de las etiquetas, como antes.

Las pruebas dibujan la copia con Ghostscript y la comparan punto a punto con la misma copia
sin girar: 0, 90, 180 y 270 grados, con recorte y sin él, editable, aplanada, rellenada dos
veces y con campos que no dicen su giro. También se ha mirado a ojo con Poppler.

Queda igual lo que se ve al escribir en la app, y puede que en Vista Previa: ahí
dibuja PDFKit.

## Sesión de edición (31-dic-2026, versión 0.1.24)

Cuatro pantallas llevaban cada una su propio historial y su propia manera de saber si había
algo sin guardar. Ahora lo hace un solo módulo, `SesionEdicion.swift`: lo que hay, lo último
que se guardó y hasta cien pasos para deshacer. Las palabras están en `CONTEXT.md`.

- **Fallos arreglados.** En «Añadir texto» y «Crear formularios», lo que se cambiaba mientras se
  guardaba contaba como guardado. En «Crear formularios» pasaba también al seguir escribiendo en
  el mismo recuadro después de guardar. «Censurar», «Rellenar», «Organizar» y «Rotar» abrían
  otro PDF sin avisar de que se perdía lo hecho.
- **Sin guardar es una comparación.** Antes era una marca que se ponía y se quitaba a mano. Al
  deshacer hasta lo guardado ya no queda nada pendiente, y girar una página cuatro veces
  tampoco cuenta como cambio.
- **La pregunta es la misma en ocho pantallas**: guardar copia, descartar o cancelar. Si el
  guardado falla o se cancela, no se abre el otro PDF. Si se cambia algo mientras se guarda, se
  vuelve a preguntar.
- **Se puede seguir editando mientras se guarda**, también en «Subrayar» y «Marcadores», que
  antes se bloqueaban.
- **Extraer tablas.** Lo corregido en una tabla sin marcar no se guarda, así que sigue
  pendiente y la pregunta lo dice.
- **Reabrir el mismo PDF** en «Añadir texto» o «Crear formularios» dejaba la página cargando
  para siempre. Salió al probar «Descartar».

Doce pruebas nuevas del módulo; con la regla de antes fallan ocho. A mano, con archivos
ficticios y guardados retrasados o fallidos a propósito, se ha visto la pregunta en las ocho
pantallas. Sin probar a mano: la nota sobre la firma en los PDF firmados y arrastrar
miniaturas en «Organizar».

Falta preguntar al volver atrás, al cerrar la ventana y al salir de la app (0.1.25).

## Avisos al volver, cerrar y salir (31-dic-2026, versión 0.1.25)

Cada ventana tiene un `ControlSalida`. La herramienta le cuenta si tiene algo sin guardar, y
«Atrás», cerrar y salir le piden permiso. Antes se hizo un prototipo aparte, y de ahí salen
estas decisiones:

- **Botón «Atrás» propio.** El del sistema cierra la herramienta aunque la app rechace el
  cambio. El propio se ve igual y solo está en las ocho herramientas que preguntan.
- **Cerrar.** Un delegado se pone delante del de SwiftUI, le pasa todo lo demás y frena el
  cierre hasta que se contesta.
- **Salir.** Con `.terminateLater` se paran las tareas y un guardado no acabaría nunca. La
  salida se cancela, se pregunta ventana por ventana y se vuelve a pedir. Si en una se cancela
  o falla el guardado, no se cierra ninguna. Por lo mismo, si se está apagando el Mac, el
  apagado se detiene.
- **Si se está guardando**, se espera. Si el guardado falla, no se sale y se ve el fallo.
- **La pregunta tiene que haberse ido** antes de cerrar o salir. Con ella a la vista AppKit no
  hace nada, y tras «Descartar» la ventana se quedaba abierta.
- «Rellenar» terminaba la escritura en la ventana principal, que al salir podía ser otra. Ahora
  lo hace en la suya.

Diez pruebas nuevas, con herramientas de mentira; con el comportamiento anterior fallaban las
nueve primeras. A mano, con archivos ficticios, se ha visto la pregunta al volver atrás en las
ocho pantallas («Organizar» usa la de «Rotar») y al cerrar en «Rellenar». También salir
con dos ventanas, salir mientras se guarda y un guardado fallido a propósito. Sin probar: volver
con el gesto de dos dedos o con ⌘[, y apagar el Mac con cambios.

## Traducir PDF (31-dic-2026, versión 0.1.26)

Tres pasos: quitar el texto, traducirlo por bloques y volver a escribirlo encima.

- **Quitar el texto.** Se leen con qpdf el contenido de la página y sus grupos y se borran solo
  las órdenes que escriben letras. El resto queda byte a byte. Los grupos se copian para cada
  página, porque otra que no se traduce puede usar el mismo. Se quita todo el texto de la página
  o nada: muchas órdenes escriben varias celdas a la vez y mueven lo que va detrás.
- **Que no se pierda nada.** Se compara la página con texto y sin él. Si ha desaparecido tinta
  lejos de las letras que dice el PDF, la página se deja como estaba. La misma comparación da el
  color de cada texto.
- **Bloques.** Vision agrupa los párrafos, listas y tablas, y las letras que se deja van en
  líneas aparte. Hubo que corregirle varias cosas: juntaba elementos de lista y celdas, y partía
  párrafos justificados.
- **Traductor.** En lote, Apple devuelve el texto sin negrita; de uno en uno la conserva. Los
  textos con un solo estilo van en lote y se les vuelve a poner; los mezclados, sueltos.
- **Tiempos.** Con el Mac cargado, el modo fiel tardó de 7 a 14 s por párrafo. En pruebas
  posteriores, 14 textos cortos en 11 s. El modo rápido no se ha medido: sus idiomas no están
  descargados.

Once pruebas nuevas, con un traductor de mentira. Al volver a escribir sin traducir 14 PDF de
prueba, el número de letras coincide en todos. A mano, con documentos inventados: traducir del
inglés, cancelar a mitad y seguir, elegir un texto con un clic, corregirlo (todo lo escrito en un
campo se deshace de una vez), pasar de página y guardar. También los avisos de páginas intactas y
de texto que no cabe, y la pregunta al volver atrás, al ir a «Ajustes» y al salir, que borran la
copia temporal. Sin probar: descargar idiomas, el modo rápido, otros pares de idiomas, un
guardado fallido y PDF reales.

## Editar texto (31-dic-2026, versión 0.1.27)

Usa lo de «Traducir», pero quita solo los textos corregidos.

- **Quitar uno sin mover los demás.** Una orden que escribe letras mueve lo que va detrás, así
  que se corta la cadena entera de órdenes seguidas sin cambio de posición. En 57 textos de seis
  PDF de prueba, 55 se separaban así. Los otros dos salían de una sola orden («Nombre:» y sus
  guiones): esos se quitan y se vuelven a escribir juntos.
- **Comprobarlo.** Al elegir un texto se compara la página con él y sin él. Se repite al guardar,
  y el resultado se compara con lo que se veía en la app. La tolerancia depende de cuánto se
  ha escrito, porque con una fija fallaban copias idénticas a la vista.
- **Guardar.** PDFKit redacta de nuevo todas las páginas, también las que no se tocan. La capa de
  qpdf (`--overlay`) desplaza el contenido en páginas giradas con recorte. El texto se añade
  como un grupo con la matriz de la página, y las demás quedan byte a byte.
- **Fallo encontrado.** Swift escribe `/` como `\/` en el JSON y qpdf no lo admite dentro de los
  datos en base64. Según el contenido, «Traducir» fallaba con un error de qpdf. Corregido ahí,
  en «Cambiar tamaño» y en PDF/A, con una prueba que falla sin el arreglo.
- **Primera vez.** Vision compila su modelo para cada app nueva. En una copia de pruebas con otro
  identificador tardó más de 20 s; después, entre 1 y 5. La pantalla de espera lo dice.

Doce pruebas nuevas. A mano, con documentos inventados: alargar un párrafo con negrita y cursiva,
reducir la letra, borrar un título, deshacer, rehacer y guardar; una celda blanca sobre azul,
«Nombre: ____», una página escaneada, un guardado fallido y la pregunta al cambiar de archivo y
al salir, que borra la copia temporal; cursiva y tamaño. Además, 49 páginas de PDF ficticios
guardadas con un cambio y con muchos a la vez, sin ningún rechazo. Sin probar a mano: el
resalte al pasar el ratón, el selector de color, un PDF firmado,
documentos de muchas páginas y PDF reales.

## Mejorar escaneos (1-ene-2027, versión 0.1.28)

Solo toca las páginas que son una imagen entera, sin texto visible ni dibujos.

- **Inclinación.** Se cuentan los puntos con tinta por filas, girándolas, y se elige el ángulo
  con más contraste entre filas. En escaneos inventados falla menos de 0,1°, también en tablas,
  donde las líneas de Vision no daban ángulo.
- **Papel.** En celdas de un milímetro se toma lo más claro de alrededor, que borra el texto y deja
  la sombra, y se divide la imagen por eso. Con un punto de blanco de 0,97 se va el grano y queda
  el lápiz; con 0,85 el lápiz casi desaparecía.
- **Borde.** Lo casi negro y liso que toca el filo. Las puntas de la cuña, más finas que una celda,
  dejaban astillas: en esos lados se marca el filo entero.
- **Fotos.** Una foto desviaba la medida del ángulo, así que se aparta su rectángulo. La primera
  regla para las fotos a toda página (mucho color o poco claro) tomaba por foto una hoja normal
  a 10 puntos con márgenes estrechos, y no la arreglaba. Ahora se mira si hay papel a menos de tres
  milímetros: entre renglones apretados siempre lo hay. Con 24 fotos de macOS, en color y en gris,
  se reconocen todas, y ninguna hoja de prueba cae por error.
- **Guardar.** Solo cambian la imagen y el contenido de esas páginas, con qpdf. Si no se gira, el
  texto reconocido se conserva; si se gira, se reconoce de nuevo. En gris se elige entre JPEG
  y sin pérdida, y en blanco y negro entre la compresión de los faxes y la normal, lo que menos ocupe.
- **OCR.** Vision leyó las mismas letras antes y después: la mejora es para leer e imprimir.

Quince pruebas nuevas y un documento nuevo en el corpus. A mano, con ese documento: pasar
páginas, cambiar la inclinación, blanquear la de la foto, quitar la vacía, deshacer, rehacer,
guardar y volver atrás con cambios;
también el escaneo en gris, que pasa de 2,1 a 3,2 MB, y un PDF que no es un escaneo.
Sin probar: escaneos reales, con arrugas o papel que transparenta, un PDF firmado y documentos
de muchas páginas.

## Insertar páginas (1-ene-2027, versión 0.1.29)

Los dos modos dan una lista de páginas, y una sola operación la guarda.

- **qpdf y no PDFKit.** Al copiar páginas de otro documento, PDFKit rompía sus enlaces y cambiaba
  los nombres de los campos. Con qpdf los enlaces siguen llegando a su página si también se
  inserta, y los campos repetidos pasan a llamarse `nombre+1`, cada uno con su dato. Las páginas
  que no se insertan no viajan escondidas en el archivo.
- **Etiquetas de accesibilidad.** Cada página etiquetada lleva un número que se busca en las
  etiquetas del documento. Al insertarla, ese número señalaría el texto de otra página, así que
  se quita.
- **Límites.** qpdf conserva los del principal y pierde los del insertado sin decir nada. Se avisa,
  igual que de las firmas y las capas.
- **Comprobarlo.** Antes de dejar el archivo en su sitio se compara cada página con la de partida:
  tamaño, giro, texto y número de anotaciones.
- **Fallos encontrados a mano.** El aviso de «no son las mismas páginas» tenía la altura fija y, al
  medirse en una columna muy estrecha, empujaba todo fuera de la ventana. Y las miniaturas no
  respondían a la pulsación por accesibilidad, así que con VoiceOver no se podían elegir.

Once pruebas nuevas. A mano, con documentos inventados: un rango mal escrito y otro bueno,
páginas en blanco junto a una vertical y a una apaisada, quitar, deshacer, rehacer, guardar
desde la pregunta al volver atrás, e intercalar con las mismas páginas y con una de menos.
Además, 32 PDF ficticios guardados con páginas de otro, una en blanco y una repetida, sin ningún
rechazo.
Sin probar a mano: arrastrar archivos a la ventana, elegir varias miniaturas con ⌘ o
mayúsculas, el menú contextual, documentos de muchas páginas, PDF firmados y escaneos reales.
