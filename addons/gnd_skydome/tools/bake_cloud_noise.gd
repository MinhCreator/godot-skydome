extends SceneTree

## Bakes cloud_noise.png, the tiling RGBA noise the sky shader builds its clouds from:
##  R - Perlin-Worley "billow", the shape of a cumulus
##  G - inverted Worley FBM, the puffs the cumulus edges are eroded into
##  B - low frequency Perlin FBM, the weather map (clusters and gaps) and the stratus
##  A - Perlin FBM, a flow field together with B, and the cirrus fibres
##
## godot --headless --path demo -s res://addons/gnd_skydome/tools/bake_cloud_noise.gd
##
## The noise is periodic by construction (its lattice wraps), not FastNoiseLite's seamless image:
## that one blends the edges over, which left straight creases across the low frequency channels.

const SIZE := 512
const OUTPUT := "res://addons/gnd_skydome/cloud_noise.png"


func _initialize() -> void:
    var perlin := _perlin_fbm(11, 4, 5)
    var worley := _worley_fbm(12, 4, 3)
    var billow := PackedFloat32Array()
    billow.resize(perlin.size())
    for i in perlin.size():
        # Perlin lifted up where the Worley cells are: round, puffy blobs with a ragged edge
        billow[i] = _remap(perlin[i], worley[i] - 1.0, 1.0, 0.0, 1.0)

    var channels := [
        _stretch(billow),
        _stretch(_worley_fbm(13, 12, 3)),
        _stretch(_perlin_fbm(14, 3, 4)),
        _stretch(_perlin_fbm(15, 6, 5)),
    ]
    var data := PackedByteArray()
    data.resize(SIZE * SIZE * 4)
    for i in SIZE * SIZE:
        for c in 4:
            data[i * 4 + c] = clampi(roundi(channels[c][i] * 255.0), 0, 255)
    var image := Image.create_from_data(SIZE, SIZE, false, Image.FORMAT_RGBA8, data)
    var error := image.save_png(ProjectSettings.globalize_path(OUTPUT))
    print("baked ", OUTPUT, " - ", error_string(error))
    quit()


## Gradient noise FBM, 0..1, whose first octave has [param period] cells across the image
func _perlin_fbm(seed: int, period: int, octaves: int) -> PackedFloat32Array:
    var values := PackedFloat32Array()
    values.resize(SIZE * SIZE)
    var amplitude := 0.5
    for octave in octaves:
        var cells := period << octave
        var gradients := _random_gradients(seed + octave * 101, cells)
        var cell_size := float(SIZE) / cells
        for y in SIZE:
            var fy := y / cell_size
            var iy := int(fy)
            var ty := fy - iy
            var sy := ty * ty * ty * (ty * (ty * 6.0 - 15.0) + 10.0)
            var y0 := iy % cells
            var y1 := (iy + 1) % cells
            for x in SIZE:
                var fx := x / cell_size
                var ix := int(fx)
                var tx := fx - ix
                var sx := tx * tx * tx * (tx * (tx * 6.0 - 15.0) + 10.0)
                var x0 := ix % cells
                var x1 := (ix + 1) % cells
                var n00 := gradients[y0 * cells + x0].dot(Vector2(tx, ty))
                var n10 := gradients[y0 * cells + x1].dot(Vector2(tx - 1.0, ty))
                var n01 := gradients[y1 * cells + x0].dot(Vector2(tx, ty - 1.0))
                var n11 := gradients[y1 * cells + x1].dot(Vector2(tx - 1.0, ty - 1.0))
                var n := lerpf(lerpf(n00, n10, sx), lerpf(n01, n11, sx), sy)
                values[y * SIZE + x] += (n * 0.7 + 0.5) * amplitude
        amplitude *= 0.5
    return values


## Inverted Worley (1 - distance to the nearest point) FBM, 0..1: the cell centres are the peaks
func _worley_fbm(seed: int, period: int, octaves: int) -> PackedFloat32Array:
    var values := PackedFloat32Array()
    values.resize(SIZE * SIZE)
    var weights := [0.625, 0.25, 0.125, 0.0625]
    for octave in octaves:
        var cells := period << octave
        var points := _random_points(seed + octave * 101, cells)
        var cell_size := float(SIZE) / cells
        for y in SIZE:
            var fy := y / cell_size
            var iy := int(fy)
            for x in SIZE:
                var fx := x / cell_size
                var ix := int(fx)
                var nearest := 2.0
                for oy in range(-1, 2):
                    var cy := iy + oy
                    var wy := posmod(cy, cells)
                    for ox in range(-1, 2):
                        var cx := ix + ox
                        var point: Vector2 = points[wy * cells + posmod(cx, cells)]
                        nearest = minf(nearest, Vector2(cx + point.x - fx, cy + point.y - fy).length())
                values[y * SIZE + x] += (1.0 - minf(nearest, 1.0)) * weights[octave]
    return values


func _random_gradients(seed: int, cells: int) -> PackedVector2Array:
    var rng := RandomNumberGenerator.new()
    rng.seed = seed
    var gradients := PackedVector2Array()
    gradients.resize(cells * cells)
    for i in gradients.size():
        gradients[i] = Vector2.from_angle(rng.randf() * TAU)
    return gradients


func _random_points(seed: int, cells: int) -> PackedVector2Array:
    var rng := RandomNumberGenerator.new()
    rng.seed = seed
    var points := PackedVector2Array()
    points.resize(cells * cells)
    for i in points.size():
        points[i] = Vector2(rng.randf(), rng.randf())
    return points


## Stretched to the full 0..1 range between the 0.5% and 99.5% percentiles: an FBM rarely reaches
## its extremes, and the shader's coverage thresholds expect them
func _stretch(values: PackedFloat32Array) -> PackedFloat32Array:
    var sorted := values.duplicate()
    sorted.sort()
    var low := sorted[int(sorted.size() * 0.005)]
    var high := sorted[int(sorted.size() * 0.995)]
    var stretched := PackedFloat32Array()
    stretched.resize(values.size())
    for i in values.size():
        stretched[i] = clampf(_remap(values[i], low, high, 0.0, 1.0), 0.0, 1.0)
    return stretched


func _remap(value: float, from_low: float, from_high: float, to_low: float, to_high: float) -> float:
    return to_low + (value - from_low) / maxf(from_high - from_low, 0.0001) * (to_high - to_low)
