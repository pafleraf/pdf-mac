# PDF Mac

App nativa para macOS (SwiftUI) con herramientas PDF al estilo de iLovePDF, pero
todo en local: ningún archivo sale del ordenador. Uso personal y del entorno cercano.

- Requisitos: Mac con Apple Silicon, macOS 27 o superior, Xcode 27.
- Motor de compresión: Ghostscript (`brew install ghostscript`). Licencia AGPL:
  válida para este uso; si se reparte la app, hay que ofrecer también el código.

## Puesta en marcha

```sh
brew install ghostscript xcodegen
xcodegen generate                 # crea PDFMac.xcodeproj a partir de project.yml
open PDFMac.xcodeproj             # o compilar y probar desde terminal:
xcodebuild test -project PDFMac.xcodeproj -scheme PDFMac -destination 'platform=macOS,arch=arm64' -derivedDataPath build
```

El `.xcodeproj` no se guarda en git: si se cambia `project.yml`, se vuelve a generar.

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
3. Conversiones: PDF↔imagen, OCR con Vision. Office↔PDF al final.
4. Extras: marca de agua, numeración, contraseñas, firma, PDF/A.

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
| Pantalla | 150 ppp, bicúbico | QFactor 0,76 (el de /ebook) | a sRGB |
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
