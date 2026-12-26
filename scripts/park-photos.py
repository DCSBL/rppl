#!/usr/bin/env python3
"""Make the aerial photos of the parks that ship with the iPhone app.

For every traced cable: a 900 m square photo around its middle, and a picture of what the ground is made of
(red = water, green = height of trees and buildings, 255 = 30 m or more, blue = distance to the shore, 255 = 60 m or
more). Around both a coarse photo of 4.5 km with its water, which the app only shows out of focus. Cables of one park
that lie close together share a photo. `ParkPhotos` finds them by the coordinate in the file name.

Dutch parks only for now, from PDOK: the national aerial photo (CC BY 4.0, opendata.beeldmateriaal.nl) the water of
TOP10NL (CC0) and the heights of AHN (CC0), measured from a plane with a laser. Never use Apple Maps images: its terms do not allow it.

Run again after a Dutch cable was traced or moved more than 100 m, and look at the water in the result:

    pip install numpy scipy pillow pyyaml
    python3 scripts/park-photos.py [park-id ...]
"""
import io
import math
import sys
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import numpy as np
import yaml
from PIL import Image
from scipy import ndimage

ROOT = Path(__file__).resolve().parent.parent
PARKS = ROOT / "RpplCore/Sources/RpplCore/Resources/Parks"
OUT = ROOT / "Rppl/Resources/ParkPhotos"
SIDE_METERS = 900
PHOTO_PIXELS = 2048
GROUND_PIXELS = 1024
# Same as in ParkPhotos.
WIDE_METERS = 4500
WIDE_PIXELS = 1024
# Same as in ParkScene: a photo further from the cable is not used.
SHARE_METERS = 100
SHORE_METERS = 60
# A dry spot in the water smaller than this is a jetty, not an island.
HOLE_SQUARE_METERS = 340
# Something bright in the water smaller than this is a wave.
WAVE_SQUARE_METERS = 8
# The app draws the towers itself. This close to a cable point, everything thinner than a tree or a dock is one.
TOWER_METERS = 40
# As in the shader.
TOP_METERS = 30
PHOTO = ("hwh/luchtfotorgb/wms/v1_0", "Actueel_ortho25", "image/jpeg")
WATER = ("brt/top10nl/wms/v1_0", "waterdeel", "image/png")
MERCATOR = "http://www.opengis.net/def/crs/EPSG/0/3857"


def lines(park):
    return [[(point["lat"], point["lon"]) for point in cable.get("points") or []] for cable in park.get("cables") or []]


def centers(park):
    """Middles of the traced cables, the biggest cable first."""
    kept = []
    for line in sorted((line for line in lines(park) if len(line) >= 2), key=len, reverse=True):
        lat, lon = (sum(axis) / len(line) for axis in zip(*line))
        if all(meters((lat, lon), other) > SHARE_METERS for other in kept):
            kept.append((lat, lon))
    return kept


def meters(one, other):
    return 111_320 * math.hypot(one[0] - other[0], (one[1] - other[1]) * math.cos(math.radians(one[0])))


def box(center, side=SIDE_METERS):
    # Web Mercator: metres grow with the distance to the equator.
    lat, lon = map(math.radians, center)
    x, y = 6_378_137 * lon, 6_378_137 * math.log(math.tan(math.pi / 4 + lat / 2))
    half = side / 2 / math.cos(lat)
    return [f"{edge:.2f}" for edge in (x - half, y - half, x + half, y + half)]


def fetch(path, query):
    with urllib.request.urlopen(f"https://service.pdok.nl/{path}?{urllib.parse.urlencode(query)}", timeout=90) as response:
        return Image.open(io.BytesIO(response.read()))


def fetch_map(path, layer, image_format, center, pixels, side=SIDE_METERS):
    return fetch(path, {
        "service": "WMS", "version": "1.3.0", "request": "GetMap", "layers": layer, "styles": "", "crs": "EPSG:3857",
        "bbox": ",".join(box(center, side)),
        "width": pixels, "height": pixels, "format": image_format,
    }).convert("RGB")


def fetch_heights(coverage, center):
    left, bottom, right, top = box(center)
    values = np.asarray(fetch("rws/ahn/wcs/v1_0", [
        ("service", "WCS"), ("version", "2.0.1"), ("request", "GetCoverage"), ("coverageId", coverage),
        ("format", "image/tiff"), ("subsettingcrs", MERCATOR), ("outputcrs", MERCATOR),
        ("subset", f"x({left},{right})"), ("subset", f"y({bottom},{top})"),
        ("scalesize", f"x({GROUND_PIXELS}),y({GROUND_PIXELS})"),
    ]))
    # Water and gaps hold a huge number.
    return np.where(np.abs(values) < 1_000, values, np.nan)


def heights(center):
    """Metres above the ground around it; 0 where the laser saw nothing."""
    surface, bare = fetch_heights("dsm_05m", center), fetch_heights("dtm_05m", center)
    # The bare ground has gaps under buildings: take the nearest measured ground, smoothed.
    gaps = np.isnan(bare)
    nearest = ndimage.distance_transform_edt(gaps, return_distances=False, return_indices=True)
    bare = np.where(gaps, ndimage.gaussian_filter(bare[tuple(nearest)], 4), bare)
    # The median drops birds, wires and other single hits.
    return ndimage.median_filter(np.nan_to_num(surface - bare), 3).clip(0, TOP_METERS)


def ramp(values, low, high):
    return np.clip((values - low) / (high - low), 0, 1)


def blurred(values, radius):
    return ndimage.uniform_filter(values, 2 * radius + 1, mode="nearest")


def near_towers(center, points):
    rows, columns = np.mgrid[0:GROUND_PIXELS, 0:GROUND_PIXELS] * (SIDE_METERS / GROUND_PIXELS) - SIDE_METERS / 2
    near = np.zeros(rows.shape, bool)
    for lat, lon in points:
        north, east = (lat - center[0]) * 111_320, (lon - center[1]) * 111_320 * math.cos(math.radians(center[0]))
        near |= np.hypot(-rows - north, columns - east) < TOWER_METERS
    return near


def ground(photo, water_map, height, towers):
    """The picture of the ground, and how much of every pixel is open water."""
    pixels = np.asarray(photo.resize((GROUND_PIXELS, GROUND_PIXELS), Image.LANCZOS), np.float32) / 255
    light = pixels @ np.array([0.3, 0.59, 0.11], np.float32)
    pixel_meters = SIDE_METERS / GROUND_PIXELS

    # The map is white where it is dry.
    water = np.asarray(water_map)[..., 0] < 225
    patches, count = ndimage.label(~water)
    sizes = np.bincount(patches.ravel(), minlength=count + 1)
    water |= sizes[patches] < HOLE_SQUARE_METERS / pixel_meters**2
    edges = blurred(water.astype(np.float32), 1)
    shore = ndimage.distance_transform_edt(water) * pixel_meters / SHORE_METERS

    # Docks and obstacles stand out from the water around them; they stay what the photo shows.
    # Around them, not on average: a gust or the sun can light up part of a lake.
    share = ndimage.gaussian_filter(water.astype(np.float32), 15)
    around = ndimage.gaussian_filter(np.where(water, light, 0), 15) / np.maximum(share, 0.01)
    contrast = light - np.maximum(around, np.median(light[water]))
    solid = water & (contrast > 0.10)
    solid &= ~towers | ndimage.binary_opening(solid, np.ones((3, 3)))
    patches, count = ndimage.label(solid, np.ones((3, 3)))
    solid &= np.bincount(patches.ravel(), minlength=count + 1)[patches] >= WAVE_SQUARE_METERS / pixel_meters**2
    # Shallow water is brighter too, but never this much.
    solid &= ndimage.maximum(contrast, patches, np.arange(count + 1))[patches] > 0.25
    wet = edges * (1 - ramp(contrast, 0.10, 0.18) * ndimage.binary_dilation(solid))

    height = np.where(towers, ndimage.grey_opening(height, 5), height)

    layers = np.stack([wet, height / TOP_METERS * (1 - edges), np.minimum(1, shore)], axis=-1)
    # 64 steps are plenty and make the file a lot smaller.
    return Image.fromarray((np.round(layers * 63) * 255 / 63).astype(np.uint8)), wet


def calm(photo, wet):
    """The photo without waves, glitter and towers on the open water: the shader makes its own."""
    wet = ndimage.zoom(wet, PHOTO_PIXELS / GROUND_PIXELS, order=1)[..., None]
    pixels = np.asarray(photo, np.float32)
    sure = (wet > 0.99).astype(np.float32)
    smooth = [ndimage.gaussian_filter(layer, (12, 12, 0)) for layer in (pixels * sure, sure)]
    return Image.fromarray((pixels + (smooth[0] / np.maximum(smooth[1], 1e-3) - pixels) * wet * (smooth[1] > 0.01)).astype(np.uint8))


def make(center, points):
    photo = fetch_map(*PHOTO, center, PHOTO_PIXELS)
    water = fetch_map(*WATER, center, GROUND_PIXELS)
    name = f"{center[0]:.6f}_{center[1]:.6f}.webp"
    picture, wet = ground(photo, water, heights(center), near_towers(center, points))
    calm(photo, wet).save(OUT / f"aerial_{name}", quality=70, method=6)
    picture.save(OUT / f"ground_{name}", lossless=True, quality=100, method=6)
    # Twice the size first: smooth water edges, and names and arrows on the map disappear.
    size = (WIDE_PIXELS, WIDE_PIXELS)
    wide = [fetch_map(*layer, center, 2 * WIDE_PIXELS, WIDE_METERS) for layer in (PHOTO, WATER)]
    wide[0].resize(size, Image.LANCZOS).save(OUT / f"wide_{name}", quality=40, method=6)
    wet = Image.fromarray(((np.asarray(wide[1])[..., 0] < 225) * 255).astype(np.uint8)).resize(size, Image.BOX)
    wet.point(lambda value: round(value / 51) * 51).save(OUT / f"widewater_{name}", lossless=True, quality=100, method=6)
    return name


def main():
    wanted = set(sys.argv[1:])
    OUT.mkdir(parents=True, exist_ok=True)
    jobs = []
    for path in sorted(PARKS.glob("*.yaml")):
        park = yaml.safe_load(path.read_text())
        if park.get("timezone") == "Europe/Amsterdam" and (not wanted or park["id"] in wanted):
            points = [point for line in lines(park) for point in line]
            jobs += [(park["id"], center, points) for center in centers(park)]
    with ThreadPoolExecutor(4) as pool:
        for (park, *_), name in zip(jobs, pool.map(lambda job: make(*job[1:]), jobs)):
            print(park, name)


if __name__ == "__main__":
    main()
