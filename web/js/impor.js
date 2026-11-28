// Impor area kerja dari SHP (zip atau .shp+.dbf+.prj), KML, atau GeoJSON.
// Hanya geometri POLYGON / MULTIPOLYGON yang diterima; file berisi titik
// atau garis ditolak. Koordinat harus berakhir di WGS84 (lon/lat).

async function bacaShp(files) {
  const { default: shp, parseShp, parseDbf, combine } = await import('https://esm.sh/shpjs@6.1.0');
  const zip = files.find((f) => /\.zip$/i.test(f.name));
  if (zip) return shp(await zip.arrayBuffer());
  const shpF = files.find((f) => /\.shp$/i.test(f.name));
  if (!shpF) throw new Error('File .shp tidak ditemukan. Pilih .shp + .dbf + .prj sekaligus, atau satu file .zip.');
  const prjF = files.find((f) => /\.prj$/i.test(f.name));
  const dbfF = files.find((f) => /\.dbf$/i.test(f.name));
  const geom = parseShp(await shpF.arrayBuffer(), prjF ? await prjF.text() : undefined);
  const attr = dbfF ? parseDbf(await dbfF.arrayBuffer()) : geom.map(() => ({}));
  return combine([geom, attr]);
}

async function bacaKml(file) {
  const { kml } = await import('https://esm.sh/@tmcw/togeojson@5.8.1');
  const dom = new DOMParser().parseFromString(await file.text(), 'text/xml');
  if (dom.querySelector('parsererror')) throw new Error('File KML tidak bisa dibaca.');
  return kml(dom);
}

const TIPE_POLYGON = new Set(['Polygon', 'MultiPolygon']);

// GeometryCollection berisi polygon saja (MultiGeometry KML) → MultiPolygon
function rapikanGeometri(g) {
  if (!g) return null;
  if (TIPE_POLYGON.has(g.type)) return g;
  if (g.type === 'GeometryCollection' && g.geometries?.length && g.geometries.every((x) => TIPE_POLYGON.has(x.type))) {
    return {
      type: 'MultiPolygon',
      coordinates: g.geometries.flatMap((x) => (x.type === 'Polygon' ? [x.coordinates] : x.coordinates)),
    };
  }
  return g;
}

function cekWgs84(fc) {
  for (const f of fc.features) {
    const titik = JSON.stringify(f.geometry.coordinates).match(/-?\d+(\.\d+)?/g)?.slice(0, 2).map(Number) || [];
    const [x, y] = titik;
    if (!(Math.abs(x) <= 180 && Math.abs(y) <= 90)) {
      throw new Error('Koordinat bukan derajat lon/lat (kemungkinan UTM). Untuk SHP sertakan file .prj (atau .zip lengkap); untuk GeoJSON ekspor ulang dengan EPSG:4326.');
    }
  }
}

/** Baca file pilihan → FeatureCollection polygon (WGS84). Lempar error kalau ditolak. */
export async function bacaAreaPolygon(fileList) {
  const files = [...fileList];
  if (!files.length) throw new Error('Pilih file dulu.');
  let hasil;
  if (files.some((f) => /\.(zip|shp)$/i.test(f.name))) hasil = await bacaShp(files);
  else if (files.some((f) => /\.kml$/i.test(f.name))) hasil = await bacaKml(files.find((f) => /\.kml$/i.test(f.name)));
  else if (files.some((f) => /\.(geo)?json$/i.test(f.name))) {
    const f = files.find((x) => /\.(geo)?json$/i.test(x.name));
    hasil = JSON.parse(await f.text());
    const crs = hasil.crs?.properties?.name || '';
    if (crs && !/4326|CRS84/.test(crs)) throw new Error(`GeoJSON memakai ${crs}. Ekspor ulang dengan EPSG:4326.`);
  } else {
    throw new Error('Format tidak didukung. Pakai SHP (.zip atau .shp+.dbf+.prj), KML, atau GeoJSON.');
  }

  // shpjs bisa mengembalikan beberapa layer (zip berisi banyak shp)
  const daftar = (Array.isArray(hasil) ? hasil : [hasil]).flatMap((h) =>
    h.type === 'FeatureCollection' ? h.features : h.type === 'Feature' ? [h] : [{ type: 'Feature', properties: {}, geometry: h }]);

  const fitur = daftar.map((f) => ({ ...f, geometry: rapikanGeometri(f.geometry) })).filter((f) => f.geometry);
  const bukan = fitur.filter((f) => !TIPE_POLYGON.has(f.geometry.type));
  if (bukan.length) {
    const tipe = [...new Set(bukan.map((f) => f.geometry.type))].join(', ');
    throw new Error(`Ditolak: file berisi ${bukan.length} fitur bukan polygon (${tipe}). Hanya area polygon yang diterima.`);
  }
  if (!fitur.length) throw new Error('Ditolak: tidak ada polygon di file ini.');

  const fc = {
    type: 'FeatureCollection',
    features: fitur.map((f) => ({
      type: 'Feature',
      properties: Object.fromEntries(Object.entries(f.properties || {}).slice(0, 8)),
      geometry: f.geometry,
    })),
  };
  cekWgs84(fc);
  return fc;
}
