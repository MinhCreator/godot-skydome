extends SceneTree

## Bakes cloud_detail_noise.png, the tiling 3D noise the cumulus are eroded into puffs with, as
## SIZE slices of SIZE x SIZE stacked from the top down (imported as a Texture3D):
##  R - inverted Worley FBM, the puffs
##  G - the same an octave finer, the smaller puffs on them
##  B - the finest wisps
##
## godot --headless --path demo -s res://addons/gnd_skydome/tools/bake_cloud_detail_noise.gd

const SIZE := 64
const OUTPUT := "res://addons/gnd_skydome/cloud_detail_noise.png"


func _initialize() -> void:
    var channels := [
        _stretch(_worley_fbm(21, 4, 3)),
        _stretch(_worley_fbm(22, 8, 2)),
        _stretch(_worley_fbm(23, 16, 1)),
    ]
    var data := PackedByteArray()
    data.resize(SIZE * SIZE * SIZE * 4)
    for i in SIZE * SIZE * SIZE:
        for c in 3:
            data[i * 4 + c] = clampi(roundi(channels[c][i] * 255.0), 0, 255)
        data[i * 4 + 3] = 255
    var image := Image.create_from_data(SIZE, SIZE * SIZE, false, Image.FORMAT_RGBA8, data)
    var error := image.save_png(ProjectSettings.globalize_path(OUTPUT))
    print("baked ", OUTPUT, " - ", error_string(error))
    quit()


## Inverted Worley (1 - distance to the nearest point) FBM, 0..1, in a SIZE cube that wraps
func _worley_fbm(seed: int, period: int, octaves: int) -> PackedFloat32Array:
    var values := PackedFloat32Array()
    values.resize(SIZE * SIZE * SIZE)
    var weights := [0.625, 0.25, 0.125]
    for octave in octaves:
        var cells := period << octave
        var points := _random_points(seed + octave * 101, cells)
        var cell_size := float(SIZE) / cells
        for z in SIZE:
            var fz := z / cell_size
            var iz := int(fz)
            for y in SIZE:
                var fy := y / cell_size
                var iy := int(fy)
                for x in SIZE:
                    var fx := x / cell_size
                    var ix := int(fx)
                    var nearest := 2.0
                    for oz in range(-1, 2):
                        var cz := iz + oz
                        var wz := posmod(cz, cells)
                        for oy in range(-1, 2):
                            var cy := iy + oy
                            var wy := posmod(cy, cells)
                            for ox in range(-1, 2):
                                var cx := ix + ox
                                var point: Vector3 = points[(wz * cells + wy) * cells + posmod(cx, cells)]
                                nearest = minf(nearest, Vector3(cx + point.x - fx, cy + point.y - fy, cz + point.z - fz).length())
                    values[(z * SIZE + y) * SIZE + x] += (1.0 - minf(nearest, 1.0)) * weights[octave]
    return values


func _random_points(seed: int, cells: int) -> PackedVector3Array:
    var rng := RandomNumberGenerator.new()
    rng.seed = seed
    var points := PackedVector3Array()
    points.resize(cells * cells * cells)
    for i in points.size():
        points[i] = Vector3(rng.randf(), rng.randf(), rng.randf())
    return points


## Stretched to the full 0..1 range between the 0.5% and 99.5% percentiles
func _stretch(values: PackedFloat32Array) -> PackedFloat32Array:
    var sorted := values.duplicate()
    sorted.sort()
    var low := sorted[int(sorted.size() * 0.005)]
    var high := sorted[int(sorted.size() * 0.995)]
    var stretched := PackedFloat32Array()
    stretched.resize(values.size())
    for i in values.size():
        stretched[i] = clampf((values[i] - low) / maxf(high - low, 0.0001), 0.0, 1.0)
    return stretched
