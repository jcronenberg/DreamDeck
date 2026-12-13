# DreamDeck
DreamDeck is a versatile Macroboard software tailored for touchscreen devices, distinguishing itself from Stream Decks and similar software by leveraging the entire screen, offering more than just simple button displays.

![image](https://github.com/jcronenberg/DreamDeck/assets/54934253/996e89e4-4991-4f19-ad1f-5c928e267af9)

## Project status
DreamDeck is in a prototype stage, so expect potential breaking changes. Use it at your own discretion.  
While the basic functionality is implemented, there are significant features yet to be added before the software reaches the alpha stage.  
Feedback and contributions are of course always welcome.

### Current features
* Local shell buttons
* Plugins, installed from within DreamDeck:
  * SSH buttons
  * Spotify integration
  * TeamSpeak integration
  * Linux exclusive touch

## Installation
### Prebuilt packages
#### Github Actions build
The latest version can be downloaded as a build artifact from Github Actions.
1. Go to [Github Actions Runs](https://github.com/jcronenberg/DreamDeck/actions?query=branch%3Amain+event%3Apush)
2. Click on the latest action run
3. At the bottom, the appropriate build artifact can be downloaded (requires to be logged in)
### Building the project from source
To build DreamDeck, ensure you have Godot 4 (latest stable version recommended) with the corresponding export templates installed (see the [official docs](https://docs.godotengine.org/en/stable/tutorials/export/exporting_projects.html#export-templates)).
```bash
# Download
## Clone the project
git clone https://github.com/jcronenberg/DreamDeck

# Build for Linux and Windows
make
# Build for just Linux
make linux
# Build for just Windows
make windows
```
The binary can now be found in `bin/`  
On Linux, you can now also install it via `make install` (requires root privileges)

### Configuring
In the main menu, plugins can be installed, enabled and disabled. You can also enter edit mode, which let's you configure the Macroboard plugin.  
The configuration files can be found in `~/.local/share/dreamdeck` after the app was once launched.
You can also specify a custom directory via a cli argument like this `--confdir=local_config` (Note that a `=` is mandatory because of the way godot handles cli arguments).  
It is not recommended to edit the config files yourself.  

## Plugins
DreamDeck ships with the Macroboard plugin. All other plugins live in [DreamDeck-plugins](https://github.com/jcronenberg/DreamDeck-plugins) and are installed from the Browse tab of the plugins menu.

### Linux exclusive touch
Normally when using a touchscreen on linux, it automatically also moves the mouse. DreamDeck let's you circumvent this by grabbing the touch device via evdev and then interpreting the touch events.  
This is only recommended for devices with more than 1 monitor connected.

## Development
To work on the plugins, clone the plugins repo into `plugins/`, which DreamDeck ignores in git and leaves out of its builds:
```bash
git clone https://github.com/jcronenberg/DreamDeck-plugins plugins
```
A plugin there takes precedence over an installed copy of it. See its README for building the Rust plugins and the plugin conventions.

## Used Addons
DreamDeck uses code from some Addons that awesome people made. Huge thanks to these projects:
* [GodotTPD](https://github.com/deep-entertainment/godottpd)
* [GODOT YT-DLP](https://github.com/Nolkaloid/godot-yt-dlp)
* [Godot UUID](https://github.com/binogure-studio/godot-uuid)
* [Dockable Container](https://github.com/gilzoide/godot-dockable-container)
* [ReorderableContainer](https://github.com/FoolLin/ReorderableContainer)
