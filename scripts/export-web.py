#!/usr/bin/env python3
"""Export the native procedural samples/materials; no rendered images or frames."""
import pathlib, subprocess, gzip, json
root = pathlib.Path(__file__).resolve().parent.parent
build = root / 'build'
build.mkdir(exist_ok=True)
out = root / 'website/glph/assets'
out.mkdir(parents=True,exist_ok=True)
source = '\n'.join((root / ('Sources/Core/'+name+'.swift')).read_text().replace('private ', '') for name in ['SceneCamera','SurfaceMaps','ProceduralForms'])
source += r'''
let target = URL(fileURLWithPath: CommandLine.arguments[1])
func save(_ values: [Float], _ name: String) throws {
    let data = values.withUnsafeBytes { Data($0) }
    try data.write(to: target.appendingPathComponent(name))
}
let forms = ProceduralForms()
for scene in [4,6,7,8] {
    forms.draw(scene: scene, time: 0, columns: 80, rows: 40, aspect: 0.6, rotate: true) { _,_,_,_,_ in }
    var packed: [Float] = []
    for s in ProceduralForms.cache[scene]! {
        packed += [s.p.x,s.p.y,s.p.z,s.n.x,s.n.y,s.n.z,s.value,Float(s.part),s.wave.x,s.wave.y]
    }
    try save(packed,"form-\(scene).bin")
    print("scene",scene,"points",packed.count/10)
}
var maps: [Float] = []
for map in SurfaceMaps.maps { for c in map { maps += [c.x,c.y,c.z] } }
try save(maps,"materials.bin")
'''
path = build / 'WebExport.swift'
path.write_text(source)
subprocess.run(['xcrun','swiftc','-O','-module-cache-path',str(build/'module-cache'),str(path),'-o',str(build/'WebExport')],check=True)
subprocess.run([str(build/'WebExport'),str(out)],check=True)
manifest = {}
for file in out.glob('*.bin'):
    data = file.read_bytes()
    dest = file.with_suffix('.bin.gz')
    dest.write_bytes(gzip.compress(data,compresslevel=9,mtime=0))
    manifest[dest.name] = {'bytes':len(data),'compressed':dest.stat().st_size}
    file.unlink()
(out / 'data.json').write_text(json.dumps(manifest,indent=2)+'\n')
print(json.dumps(manifest,indent=2))
