# Godot Skydome

![Screenshot 1](docs/screenshots/screenshot2.jpg)
![Screenshot 2](docs/screenshots/screenshot3.jpg)
![Screenshot 3](docs/screenshots/screenshot1.jpg)

## Features

* time of the day
* day of the year
* sun and moon discs
* stars
* clouds - cumulus, stratus and cirrus, billowing, lit through their own thickness
* storm clouds (`clouds_storminess`) lit up by lightning (`lightning_flash`)
* rainbow
* atmosphere scattering
* screen space lightshafts (for sun and moon)
* environment control (light, fogs)

## Assumptions

* artistic appearance over physical correctness
* as low gpu cost as possible
* ease of use
* part of bigger ecosystem

## Usage

* Add Skydome node to the 3D scene
* Add DirectionalLight3D and WorldEnvironment
* Create Environment in WorldEnvironment
* Setup Skydome's paths to DirectionalLight3D and WorldEnvironment

![Usage Screenshot](docs/screenshots/usage1.jpg)

## Clouds

* `clouds_coverage` - how cloudy the sky is. With `clouds_auto_types` on (the default) it picks
  the kinds of cloud too: a few cumulus and cirrus in a fair sky, heaped cumulus towards the middle,
  a stratus overcast at the top
* `clouds_storminess` - the clouds before and in a storm: towering cumulonimbus with dark bases,
  a heavy overcast, dimmer light
* `clouds_auto_types` off - `clouds_cumulus`, `clouds_stratus` and `clouds_cirrus` set the amount
  of each kind directly, e.g. from a weather system
* `clouds_half_resolution` - draws the clouds at half the resolution: much cheaper, slightly softer
  edges
* the clouds billow and drift as the time of day advances (`clouds_evolution_speed`,
  `clouds_wind_*`)
* `addons/gnd_skydome/cloud_noise.png` is baked by `tools/bake_cloud_noise.gd`:
  `godot --headless --path demo -s res://addons/gnd_skydome/tools/bake_cloud_noise.gd`
