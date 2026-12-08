#!/bin/zsh
# Comprime cada PDF del corpus con los ajustes predefinidos de Ghostscript
# y muestra tamaños y reducción. Es la referencia a superar en la fase 2.
# Uso: scripts/linea-base.sh [carpeta-con-pdf]   (por defecto el corpus generado)

set -u
origen=${1:-pruebas/corpus/generados}
salida=pruebas/resultados/linea-base
mkdir -p $salida

# /screen ≈ 72 ppp, /ebook ≈ 150 ppp, /printer y /prepress ≈ 300 ppp
ajustes=(screen ebook printer prepress)

mb() { printf "%.2f" $(( $1 / 1048576.0 )) }

printf "%-24s %9s" "archivo" "original"
for a in $ajustes; do printf " %16s" "/$a"; done
print

for pdf in $origen/*.pdf(N); do
  nombre=${pdf:t:r}
  original=$(stat -f %z $pdf)
  printf "%-24s %7s MB" ${pdf:t} $(mb $original)
  for a in $ajustes; do
    destino=$salida/$nombre-$a.pdf
    if gs -q -dNOPAUSE -dBATCH -dSAFER -sDEVICE=pdfwrite -dCompatibilityLevel=1.7 \
          -dPDFSETTINGS=/$a -sOutputFile=$destino $pdf >/dev/null 2>&1 && [[ -s $destino ]]; then
      t=$(stat -f %z $destino)
      printf " %7s MB %4d%%" $(mb $t) $(( 100 - t * 100 / original ))
    else
      printf " %16s" "falla"
    fi
  done
  print
done
print "\nPDF resultantes en $salida (el % es la reducción respecto al original)"
