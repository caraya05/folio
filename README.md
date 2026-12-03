<p align="center">
  <img src="docs/icono.png" width="128" alt="Icono de Folio">
</p>

<h1 align="center">Folio</h1>

<p align="center">
  <b>Todo lo que necesitas hacer con un PDF, en una ventana.</b><br>
  Unir, ordenar, girar, extraer, dividir, firmar y comprimir.
</p>

<p align="center">
  <a href="https://github.com/caraya05/folio/releases/latest/download/Folio.zip"><b>⬇︎ Descargar Folio para Mac</b></a>
  · macOS 26 o posterior · Apple silicon e Intel · Gratis y de código abierto
</p>

<p align="center">
  <a href="https://github.com/caraya05/folio/releases/latest"><img src="https://img.shields.io/github/v/release/caraya05/folio?label=versi%C3%B3n&color=orange" alt="Versión"></a>
  <a href="https://github.com/caraya05/folio/releases"><img src="https://img.shields.io/github/downloads/caraya05/folio/total?label=descargas" alt="Descargas"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-black?logo=apple" alt="macOS 26 o posterior">
  <a href="LICENSE"><img src="https://img.shields.io/badge/licencia-MIT-blue" alt="Licencia MIT"></a>
</p>

<p align="center">
  <img src="docs/ventana.png" width="820" alt="Folio con dos PDFs unidos y sus páginas en miniatura">
</p>

---

## Qué hace

- **Unir**: arrastra varios PDFs (y también fotos) y se juntan en uno.
- **Ordenar**: arrastra las miniaturas para cambiar el orden de las páginas.
- **Girar, borrar y extraer** páginas (elige varias con ⌘-clic o ⇧-clic).
- **Dividir**: un PDF por cada página, de una vez.
- **Firmar**: dibuja tu firma con el ratón o el trackpad, o escríbela en letra manuscrita. Se guarda para la próxima vez; haz clic en la página donde quieras ponerla. Luego puedes **moverla** arrastrándola, **cambiar su tamaño** con el punto azul de la esquina o **borrarla** (⌫). Al guardar queda **incrustada** en el PDF.
- **Comprimir**, en dos niveles:
  - **Equilibrada**: se ve bien y pesa menos.
  - **Máxima**: para enviar por correo o WhatsApp.

  El texto sigue siendo seleccionable, y se guarda siempre como copia: el original no se toca.

Alternativa gratuita a PDF Expert y a las webs para unir o comprimir PDFs.

## Instalación

1. [Descarga **Folio.zip**](https://github.com/caraya05/folio/releases/latest/download/Folio.zip) y ábrelo.
2. Arrastra **Folio** a **Aplicaciones**.
3. **La primera vez**, macOS dirá que no puede comprobar la app (no está firmada con una cuenta de pago de Apple). Ve a **Ajustes del Sistema › Privacidad y seguridad** y pulsa **«Abrir igualmente»**. O en el Terminal:
   ```bash
   xattr -dr com.apple.quarantine /Applications/Folio.app
   ```

## Privacidad

Tus documentos **no salen de tu Mac**: todo se hace con PDFKit, el motor de PDF del propio sistema. Sin internet, sin cuentas, sin estadísticas. La firma se guarda solo en tu Mac (`~/Library/Application Support/Folio`).

## Preguntas frecuentes

- **¿Por qué macOS dice que no puede comprobar la app?** Porque no está firmada con una cuenta de desarrollador de pago de Apple (cuesta 99 $ al año). El código está aquí, a la vista. Ábrela una vez con «Abrir igualmente» (ver arriba) y no vuelve a preguntar.
- **¿Cómo la actualizo?** Descarga la versión nueva y reemplaza la app en **Aplicaciones**. Tus datos y ajustes se conservan.
- **¿Cómo la desinstalo?** Arrástrala a la Papelera, o usa [Barrido](https://github.com/caraya05/barrido) para quitarla junto con sus ajustes.
- **¿Se modifica mi PDF original?** No. Folio siempre guarda una copia nueva.
- **¿La firma tiene validez legal?** Es una firma dibujada, como la que pondrías a mano en papel; no es una firma digital con certificado.

## Compilar desde el código

```bash
xcode-select --install
git clone https://github.com/caraya05/folio.git
cd folio
./compilar.sh
open build/Folio.app
```

## Más apps de la misma familia

Todas gratis, de código abierto y sin enviar nada a internet.

| | | |
|---|---|---|
| <img src="https://raw.githubusercontent.com/caraya05/faro/main/docs/icono.png" width="40" alt=""> | [**Faro**](https://github.com/caraya05/faro) | Avisos a pantalla completa que no se te escapan. |
| <img src="https://raw.githubusercontent.com/caraya05/barrido/main/docs/icono.png" width="40" alt=""> | [**Barrido**](https://github.com/caraya05/barrido) | Desinstala apps del todo, con los archivos que dejan escondidos. |
| <img src="https://raw.githubusercontent.com/caraya05/transforma/main/docs/icono.png" width="40" alt=""> | [**Transforma**](https://github.com/caraya05/transforma) | Convierte fotos, vídeos y audio arrastrando y soltando. |
| <img src="https://raw.githubusercontent.com/caraya05/burbuja/main/docs/icono.png" width="40" alt=""> | [**Burbuja**](https://github.com/caraya05/burbuja) | Graba tu pantalla con tu cámara en una burbuja. |
| <img src="https://raw.githubusercontent.com/caraya05/pulso/main/docs/icono.png" width="40" alt=""> | [**Pulso**](https://github.com/caraya05/pulso) | CPU, memoria y red en la barra de menús, y qué app frena tu Mac. |

## Licencia

[MIT](LICENSE).

---

<details>
<summary><b>English</b></summary>

**Folio** is a simple PDF toolkit for Mac: merge PDFs and images, reorder pages by dragging, rotate/delete/extract pages, split into single pages, sign (draw or type, stamped into the page), and compress at two levels while keeping text selectable. Everything runs locally with PDFKit. macOS 26+, universal. [Download](https://github.com/caraya05/folio/releases/latest/download/Folio.zip). MIT license.

</details>
