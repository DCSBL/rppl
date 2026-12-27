#!/usr/bin/env python3
"""Make the aerial photos of the parks that ship with the iPhone app.

For every traced cable: a 900 m square photo around its middle, and a picture of what the ground is made of
(red = water, green = height of trees and buildings, 255 = 30 m or more, blue = distance to the shore, 255 = 60 m or
more). Around both a coarse photo of 4.5 km with its water, which the app only shows out of focus. Cables of one park
that lie close together share a photo. `ParkPhotos` finds them by the coordinate in the file name.

Only open data, credited inside every photo (`ParkPhotos` shows it) and in `LEGAL.md`:
- Dutch parks: the national aerial photo of PDOK, the water of TOP10NL and the heights of AHN, measured from a plane.
- German and Belgian parks: the aerial photo of the state or region (`SOURCES`), the water of OpenStreetMap by way of
  Overture Maps, and the heights of trees estimated from satellite photos (CHMv2 of Meta and WRI; no buildings).
- English parks: the Environment Agency has no usable open photo of any of them. The app draws the land there.
- Not in the app: Pinneberg (cablesport-arena-pinneberg), whose photo is older than its lake. Try again now and then.
Never use Apple Maps images: its terms do not allow it. Some servers only answer in Europe.

Run again after a cable was traced or moved more than 100 m, and look at the water in the result:

    pip install numpy scipy pillow pyyaml pyarrow rasterio shapely
    python3 scripts/park-photos.py [park-id or region ...]
"""
import functools
import io
import itertools
import math
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import numpy as np
import pyarrow.dataset
import pyarrow.fs
import rasterio
import shapely
import yaml
from PIL import Image, ImageDraw
from rasterio.windows import from_bounds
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
PDOK = "https://service.pdok.nl"
WATER = (f"{PDOK}/brt/top10nl/wms/v1_0", "waterdeel")
CC_BY = "CC BY 4.0", "https://creativecommons.org/licenses/by/4.0/"
DL_BY = "dl-de/by-2-0", "https://www.govdata.de/dl-de/by-2-0"
DL_ZERO = "dl-de/zero-2-0", "https://www.govdata.de/dl-de/zero-2-0"
FLEMISH = "Modellicentie Gratis Hergebruik", "https://data.vlaanderen.be/id/licentie/modellicentie-gratis-hergebruik/v1.0"
# Per region: map server, layer, whose photos, licence, parks.
SOURCES = {
    "Netherlands": (f"{PDOK}/hwh/luchtfotorgb/wms/v1_0", "Actueel_ortho25", "opendata.beeldmateriaal.nl", CC_BY, ()),
    "Baden-Württemberg": (
        "https://owsproxy.lgl-bw.de/owsproxy/ows/WMS_LGL-BW_ATKIS_DOP_20_C", "IMAGES_DOP_20_RGB",
        "LGL-BW (2026), www.lgl-bw.de", DL_BY,
        ("wakepark-pfullendorf", "wakepark-tunisee-freiburg", "wasserski-st-leon"),
    ),
    "Bavaria": (
        "https://geoservices.bayern.de/od/wms/dop/v1/dop20", "by_dop20c",
        "Bayerische Vermessungsverwaltung, www.geodaten.bayern.de", CC_BY,
        ("chill-and-wake-friedberg", "friedenhainsee-parkstetten", "gufi-see-gundelfingen", "turncable-thannhausen",
         "wake-and-groove-geisenfeld", "wakepark-brombachsee", "wakepark-thulba", "waketoolz-wakepark-woerth",
         "wasserskipark-aschheim", "wildwakepark-steinberger-see"),
    ),
    "Brandenburg": (
        "https://isk.geobasis-bb.de/mapproxy/dop20c/service/wms", "bebb_dop20c", "GeoBasis-DE/LGB", DL_BY,
        ("wakepark-grossbeeren", "wasserskipark-zossen", "wet-and-wild-velten"),
    ),
    "Hamburg": (
        "https://geodienste.hamburg.de/wms_dop_zeitreihe_belaubt", "dop_zeitreihe_belaubt",
        "Freie und Hansestadt Hamburg, Landesbetrieb Geoinformation und Vermessung", DL_BY,
        ("wasserski-wakeboard-hamburg",),
    ),
    "Hesse": (
        "https://www.gds-srv.hessen.de/cgi-bin/lika-services/ogc-free-images.ows", "he_dop_rgb",
        "HVBG Hessen, hvbg.hessen.de", DL_ZERO,
        ("cable-park-twistesee", "hot-sport-seepark-niederweimar", "southlake-heuchelheim",
         "wasserski-kirchheim-seepark"),
    ),
    "Lower Saxony": (
        "https://opendata.lgln.niedersachsen.de/doorman/noauth/dop_wms", "ni_dop20", "LGLN (2026)", CC_BY,
        ("beachclub-nethen-rastede", "blue-bay-spadener-see-schiffdorf", "wake-and-ski-blauer-see-garbsen"),
    ),
    "Mecklenburg-Vorpommern": (
        "https://www.geodaten-mv.de/dienste/adv_dop", "mv_dop", "GeoBasis-DE/M-V 2026", CC_BY,
        ("cable-park-ruegen-zirkow", "supieria-rostock", "wasserskilift-zachun", "wasserskiseilbahn-neubrandenburg"),
    ),
    "North Rhine-Westphalia": (
        "https://www.wms.nrw.de/geobasis/wms_nw_dop", "nw_dop_rgb", "Geobasis NRW", DL_ZERO,
        ("blaue-lagune-wachtendonk", "suedsee-wakepark-xanten", "thebricks-duisburg", "wakebeach-257-dormagen",
         "wasserski-bleibtreusee", "wasserski-hamm", "wasserski-langenfeld", "wasserski-paderborn",
         "wasserski-wakeboard-kalletal"),
    ),
    "Rhineland-Palatinate": (
        "https://geo4.service24.rlp.de/wms/rp_dop20.fcgi", "rp_dop20",
        "GeoBasis-DE/LVermGeoRP (2026), www.lvermgeo.rlp.de", DL_BY,
        ("wakepark-triolago-riol",),
    ),
    "Saxony": (
        "https://geodienste.sachsen.de/wms_geosn_dop-rgb/guest", "sn_dop_020", "Geodaten Sachsen", DL_BY,
        ("cable-dresden", "pineapple-wakepark-rossau", "wake-and-beach-halbendorf"),
    ),
    "Saxony-Anhalt": (
        "https://www.geodatenportal.sachsen-anhalt.de/wss/service/ST_LVermGeo_DOP_WMS_OpenData/guest",
        "lsa_lvermgeo_dop20_2", "GeoBasis-DE/LVermGeo ST", DL_BY,
        ("goitzsche-wakepark-pouch", "strandparx-cable-island-magdeburg"),
    ),
    "Schleswig-Holstein": (
        "https://dienste.gdi-sh.de/WMS_SH_DOP20col_OpenGBD", "sh_dop20_rgb", "GeoBasis-DE/LVermGeo SH", CC_BY,
        ("cablesport-arena-pinneberg", "spotz-wakeboard-park-norderstedt", "wakepark-fehmarn", "wasserski-jagel",
         "wasserskipark-damp"),
    ),
    "Flanders": (
        "https://geo.api.vlaanderen.be/OMWRGBMRVL/wms", "Ortho", "Luchtopnamen Digitaal Vlaanderen", FLEMISH,
        ("goodlife-hoogstraten", "lakeside-paradise-knokke", "outsider-oudenaarde", "terhills-dilsen-stokkem",
         "wakeup-antwerp"),
    ),
    "Wallonia": (
        "https://geoservices.wallonie.be/arcgis/services/IMAGERIE/ORTHO_LAST/MapServer/WMSServer", "0",
        "Service public de Wallonie", CC_BY,
        ("dock79-saint-ghislain", "spin-froidchapelle"),
    ),
}
# Parks whose coarse photo runs into the region next door.
NEIGHBORS = {
    "blaue-lagune-wachtendonk": "Netherlands",
    "goodlife-hoogstraten": "Netherlands",
    "gufi-see-gundelfingen": "Baden-Württemberg",
    "wake-and-beach-halbendorf": "Brandenburg",
    "wasserski-wakeboard-hamburg": "Lower Saxony",
}
OVERTURE = "overturemaps-us-west-2/release/2026-12-16.0/theme=base/type=water"
CANOPY = "/vsicurl/https://dataforgood-fb-data.s3.amazonaws.com/forests/v2/global/dinov3_global_chm_v2_ml3/chm"
COPYRIGHT_TAG = 0x8298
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


def fetch(url, query):
    for wait in (2, 5, 10, None):
        try:
            with urllib.request.urlopen(f"{url}?{urllib.parse.urlencode(query)}", timeout=90) as response:
                return Image.open(io.BytesIO(response.read()))
        except urllib.error.HTTPError:
            # Busy servers answer all sorts of errors.
            if wait is None:
                raise
            time.sleep(wait)


def fetch_map(url, layer, center, pixels, side=SIDE_METERS, image_format="image/jpeg"):
    return fetch(url, {
        "service": "WMS", "version": "1.3.0", "request": "GetMap", "layers": layer, "styles": "", "crs": "EPSG:3857",
        "bbox": ",".join(box(center, side)),
        "width": pixels, "height": pixels, "format": image_format,
    }).convert("RGB")


def fetch_heights(coverage, center):
    left, bottom, right, top = box(center)
    values = np.asarray(fetch(f"{PDOK}/rws/ahn/wcs/v1_0", [
        ("service", "WCS"), ("version", "2.0.1"), ("request", "GetCoverage"), ("coverageId", coverage),
        ("format", "image/tiff"), ("subsettingcrs", MERCATOR), ("outputcrs", MERCATOR),
        ("subset", f"x({left},{right})"), ("subset", f"y({bottom},{top})"),
        ("scalesize", f"x({GROUND_PIXELS}),y({GROUND_PIXELS})"),
    ]))
    # Water and gaps hold a huge number.
    return np.where(np.abs(values) < 1_000, values, np.nan)


def laser_heights(center):
    """Metres above the ground around it; 0 where the laser saw nothing."""
    surface, bare = fetch_heights("dsm_05m", center), fetch_heights("dtm_05m", center)
    # The bare ground has gaps under buildings: take the nearest measured ground, smoothed.
    gaps = np.isnan(bare)
    nearest = ndimage.distance_transform_edt(gaps, return_distances=False, return_indices=True)
    bare = np.where(gaps, ndimage.gaussian_filter(bare[tuple(nearest)], 4), bare)
    # The median drops birds, wires and other single hits.
    return ndimage.median_filter(np.nan_to_num(surface - bare), 3).clip(0, TOP_METERS)


def canopy_heights(center):
    """Metres of the trees, estimated from satellite photos; 0 elsewhere."""
    left, bottom, right, top = map(float, box(center))
    world = math.tau * 6_378_137
    height = np.zeros((GROUND_PIXELS, GROUND_PIXELS), np.float32)
    # A photo can lie across the edge of a map tile.
    columns = {int((x / world + 0.5) * 1024) for x in (left, right)}
    rows = {int((0.5 - y / world) * 1024) for y in (bottom, top)}
    for column, row in itertools.product(columns, rows):
        tile = "".join(str((column >> bit & 1) + 2 * (row >> bit & 1)) for bit in range(9, -1, -1))
        with rasterio.open(f"{CANOPY}/{tile}.tif") as canopy:
            height = np.maximum(height, canopy.read(
                1, window=from_bounds(left, bottom, right, top, canopy.transform), boundless=True, fill_value=0,
                out_shape=height.shape, resampling=rasterio.enums.Resampling.bilinear,
            ))
    return height.clip(0, TOP_METERS)


def open_water(center):
    """The lakes and rivers of OpenStreetMap around a place, in Web Mercator."""
    left, bottom, right, top = map(float, box(center, WIDE_METERS))
    west, east = (math.degrees(x / 6_378_137) for x in (left, right))
    south, north = (math.degrees(math.atan(math.sinh(y / 6_378_137))) for y in (bottom, top))
    side = pyarrow.dataset.field
    rows = overture().to_table(columns=["geometry", "subtype", "class"], filter=(
        (side("bbox", "xmin") < east) & (side("bbox", "xmax") > west)
        & (side("bbox", "ymin") < north) & (side("bbox", "ymax") > south)
    )).to_pylist()
    shapes = [shapely.from_wkb(row["geometry"]) for row in rows if row["class"] != "swimming_pool"]
    return [shapely.transform(shape, mercator) for shape in shapes if shape.geom_type in ("Polygon", "MultiPolygon")]


@functools.cache
def overture():
    return pyarrow.dataset.dataset(OVERTURE, filesystem=pyarrow.fs.S3FileSystem(anonymous=True, region="us-west-2"))


def mercator(points):
    lon, lat = np.radians(points).T
    return np.stack([6_378_137 * lon, 6_378_137 * np.arcsinh(np.tan(lat))], axis=1)


def drawn_water(shapes, center, pixels, side=SIDE_METERS):
    """The same picture as the Dutch water map: white where it is dry."""
    left, bottom, right, top = map(float, box(center, side))
    picture = Image.new("L", (pixels, pixels), 255)
    for shape in shapes:
        layer = Image.new("1", picture.size)
        draw = ImageDraw.Draw(layer)
        for part in getattr(shape, "geoms", [shape]):
            for ring, wet in [(part.exterior, 1)] + [(hole, 0) for hole in part.interiors]:
                corners = (np.asarray(ring.coords) - (left, top)) / (right - left, bottom - top) * pixels
                draw.polygon([tuple(corner) for corner in corners], fill=wet)
        picture.paste(0, mask=layer)
    return picture.convert("RGB")


def filled(photo, center, neighbor):
    """The coarse photo without the white beyond the border: from the region next door, or else the colour around it."""
    pixels = np.asarray(photo, np.float32)
    patches, count = ndimage.label((pixels > 250).all(axis=-1))
    white = np.bincount(patches.ravel(), minlength=count + 1) > pixels.shape[0] ** 2 / 200
    white[0] = False
    beyond = white[patches]
    if beyond.any() and neighbor:
        other = np.asarray(fetch_map(*SOURCES[neighbor][:2], center, photo.width, WIDE_METERS), np.float32)
        pixels = np.where(beyond[..., None], other, pixels)
        beyond &= (other > 250).all(axis=-1)
    if beyond.any():
        beyond = ndimage.binary_dilation(beyond, iterations=3)
        nearest = ndimage.distance_transform_edt(beyond, return_distances=False, return_indices=True)
        smooth = ndimage.gaussian_filter(pixels[tuple(nearest)], (60, 60, 0))
        pixels = np.where(beyond[..., None], smooth, pixels)
    return Image.fromarray(pixels.astype(np.uint8))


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


def make(park, region, center, points):
    server, layer, owner, (license_name, license_url), _ = SOURCES[region]
    photo = fetch_map(server, layer, center, PHOTO_PIXELS)
    around = filled(fetch_map(server, layer, center, 2 * WIDE_PIXELS, WIDE_METERS), center, NEIGHBORS.get(park))
    credit = f"{owner}, {license_name}"
    if park in NEIGHBORS:
        credit += f"; {SOURCES[NEIGHBORS[park]][2]}, {SOURCES[NEIGHBORS[park]][3][0]}"
    # Twice the size first: smooth water edges, and names and arrows on the map disappear.
    if region == "Netherlands":
        water = fetch_map(*WATER, center, GROUND_PIXELS, image_format="image/png")
        wide_water = fetch_map(*WATER, center, 2 * WIDE_PIXELS, WIDE_METERS, "image/png")
        height = laser_heights(center)
    else:
        shapes = open_water(center)
        water = drawn_water(shapes, center, GROUND_PIXELS)
        wide_water = drawn_water(shapes, center, 2 * WIDE_PIXELS, WIDE_METERS)
        height = canopy_heights(center)
        credit += "; OpenStreetMap contributors; Meta, WRI, Vantor"
    name = f"{center[0]:.6f}_{center[1]:.6f}.webp"
    picture, wet = ground(photo, water, height, near_towers(center, points))
    exif = Image.Exif()
    # The app splits it at the last space. Plain ASCII only.
    exif[COPYRIGHT_TAG] = f"{credit} {license_url}"
    calm(photo, wet).save(OUT / f"aerial_{name}", quality=70, method=6, exif=exif)
    picture.save(OUT / f"ground_{name}", lossless=True, quality=100, method=6)
    size = (WIDE_PIXELS, WIDE_PIXELS)
    around.resize(size, Image.LANCZOS).save(OUT / f"wide_{name}", quality=40, method=6)
    wet = Image.fromarray(((np.asarray(wide_water)[..., 0] < 225) * 255).astype(np.uint8)).resize(size, Image.BOX)
    wet.point(lambda value: round(value / 51) * 51).save(OUT / f"widewater_{name}", lossless=True, quality=100, method=6)
    return name


def region_of(park):
    if park.get("timezone") == "Europe/Amsterdam":
        return "Netherlands"
    return next((region for region, source in SOURCES.items() if park["id"] in source[-1]), None)


def main():
    wanted = set(sys.argv[1:])
    OUT.mkdir(parents=True, exist_ok=True)
    jobs = []
    for path in sorted(PARKS.glob("*.yaml")):
        park = yaml.safe_load(path.read_text())
        region = region_of(park)
        if region and (not wanted or wanted & {park["id"], region}):
            points = [point for line in lines(park) for point in line]
            jobs += [(park["id"], region, center, points) for center in centers(park)]
    with ThreadPoolExecutor(4) as pool:
        for (park, *_), name in zip(jobs, pool.map(lambda job: make(*job), jobs)):
            print(park, name, flush=True)


if __name__ == "__main__":
    main()
