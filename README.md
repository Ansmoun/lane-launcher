# lane-launcher

Lanzador de aplicaciones para [LaneTK](https://github.com/Ansmoun/lanetk).
Forma parte del ecosistema del entorno [Lane](https://github.com/Ansmoun/lane)
pero es autónomo.

Es un daemon con trigger file. Se arranca una sola vez y permanece vivo.
El atajo de teclado escribe al trigger para mostrarlo u ocultarlo.

## Requisitos

- LuaJIT
- LaneTK en `/opt/lanetk` o clonado en `~/proyectos/lanetk`
- Servidor X
- `fd` (opcional, para búsqueda)
- Un gestor de ventanas o un compositor

## Instalación

```sh
git clone https://github.com/Ansmoun/lane-launcher.git
cd lane-launcher
sudo tools/install.sh
```

## Uso

Arrancar el daemon:

```sh
/opt/lane-launcher/run /opt/lane-launcher/lane-launcher.lua
```

Desde un atajo de teclado, usar el wrapper que lo arranca si no está vivo:

```sh
/opt/lane-launcher/tools/lane-trigger.sh launcher /tmp/lane-launcher.cmd
```

O directamente, si el daemon ya está arrancado:

```sh
echo toggle > /tmp/lane-launcher.cmd
```

## Licencia

GPL-3.0. Ver [LICENSE](LICENSE).
