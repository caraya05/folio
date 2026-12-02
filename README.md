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

---

## Qué hace

- **Unir**: arrastra varios PDFs (y también fotos) y se juntan en uno.
- **Ordenar**: arrastra las miniaturas para cambiar el orden de las páginas.
- **Girar, borrar y extraer** páginas (elige varias con ⌘-clic o ⇧-clic).
- **Dividir**: un PDF por cada página, de una vez.
- **Firmar**: dibuja tu firma con el ratón o el trackpad, o escríbela en letra manuscrita. Se guarda para la próxima vez; haz clic en la página donde quieras ponerla y queda **incrustada** en el PDF.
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

## Compilar desde el código

```bash
xcode-select --install
git clone https://github.com/caraya05/folio.git
cd folio
./compilar.sh
open build/Folio.app
```

## Más apps de la misma familia

| | |
|---|---|
| [**Faro**](https://github.com/caraya05/faro) | Recordatorios a pantalla completa que no se te escapan. |
| [**Barrido**](https://github.com/caraya05/barrido) | Desinstala apps del todo, con los archivos que dejan escondidos. |
| [**Transforma**](https://github.com/caraya05/transforma) | Convierte fotos, vídeos y audio arrastrando y soltando. |
| [**Burbuja**](https://github.com/caraya05/burbuja) | Graba tu pantalla con tu cámara en una burbuja. |

## Licencia

[MIT](LICENSE).

---

<details>
<summary><b>English</b></summary>

**Folio** is a simple PDF toolkit for Mac: merge PDFs and images, reorder pages by dragging, rotate/delete/extract pages, split into single pages, sign (draw or type, stamped into the page), and compress at two levels while keeping text selectable. Everything runs locally with PDFKit. macOS 26+, universal. [Download](https://github.com/caraya05/folio/releases/latest/download/Folio.zip). MIT license.

</details>
