# lane-launcher (ARCHIVADO)

> **Este proyecto fue movido a [lane-bar](https://github.com/Ansmoun/lane-bar).**
>
> El launcher ahora vive embebido en el daemon de la barra: se abre y
> se cierra por socket, con cero spawn en cada toggle. No instalar
> este repo.

## Instalación

Instalar lane-bar:

```sh
git clone https://github.com/Ansmoun/lane-bar.git
cd lane-bar
sudo tools/install.sh
```

## Atajo

En `sxhkdrc`:

```
super + d
    /opt/lane-bar/bin/lane-bar toggle-launcher
```

## Historia

El launcher fue un daemon autónomo con trigger file
(`/tmp/lane-launcher.cmd`). Con la fusión en lane-bar, el toggle dejó
de pagar un spawn por invocación y el binario interactivo
(`tools/lane-trigger.sh`) quedó obsoleto.

## Licencia

GPL-3.0. Ver [LICENSE](LICENSE).
