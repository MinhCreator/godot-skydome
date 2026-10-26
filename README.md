# Godot Skydome

![Screenshot 1](docs/screenshots/screenshot2.jpg)
![Screenshot 2](docs/screenshots/screenshot3.jpg)
![Screenshot 3](docs/screenshots/screenshot1.jpg)

## Features

* time of the day
* day of the year
* sun and moon discs
* stars
* volumetric cumulus (raymarched: flat bases, cauliflower tops, puffs shading each other), a stratus
  overcast and cirrus, billowing
* cloud shadows on the ground (a compositor effect)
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
  of each kind directly, e.g. from a weather system. With it on they show what it picked, and
  moving one of them in the editor turns it off
* `clouds_ground_shadows` - the clouds cast shadows on the scene, `clouds_ground_shadow_strength`
  how dark. The clouds stay over the ground as the camera moves, so the shadows line up with them
* the clouds billow and drift as the time of day advances (`clouds_evolution_speed`,
  `clouds_wind_*`); `clouds_preview_in_editor` plays them in the editor, where the time stands still
* `addons/gnd_skydome/cloud_noise.png` (2D shapes) and `cloud_detail_noise.png` (3D puffs, imported
  as a Texture3D) are baked by the scripts in `tools/`, e.g.
  `godot --headless --path demo -s res://addons/gnd_skydome/tools/bake_cloud_detail_noise.gd`

## Performance

The cumulus are raymarched, which is most of the cost. The switches, in the Performance group and
in the project settings (`gnd_skydome/...`, with `apply_project_settings` on):

* `clouds_half_resolution` - the clouds at half the resolution
* `clouds_volumetric` - off, the cumulus are a flat layer: far cheaper, flat looking
* `clouds_max_steps` - the most steps through the cumulus (24 - 128): fewer is cheaper and grainier
* `clouds_detailed_lighting` - the puffs shade each other; off, only the heaps do
* `clouds_ground_shadows` - the shadows on the ground
* `sunshafts_enabled`

A whole 2560x1440 frame of sky with half of it cloudy, on an RTX 5050 Laptop, with the default
`clouds_softness` of 0.12:

| Settings | GPU time |
|---|---|
| defaults (volumetric, full resolution, 128 steps, detailed lighting) | 11.9 ms |
| `clouds_max_steps` 64 | 7.0 ms |
| `clouds_max_steps` 32 | 4.4 ms |
| `clouds_max_steps` 32, no `clouds_detailed_lighting` | 3.0 ms |
| `clouds_half_resolution` | 3.5 ms |
| `clouds_half_resolution`, `clouds_max_steps` 32 | 1.9 ms |
| `clouds_half_resolution`, `clouds_max_steps` 32, no `clouds_detailed_lighting` | 1.5 ms |
| `clouds_volumetric` off | 1.4 ms |
| `clouds_volumetric` off, `clouds_half_resolution` | 0.9 ms |

A softer `clouds_softness` lets the rays further into the clouds before they stop, and costs more:
0.3 - 20 ms, 0.55 - 29 ms at the defaults.
