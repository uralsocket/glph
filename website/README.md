# glph web preview

`glph/` is a dependency-free static page for https://gleb.day/glph/.

Run `python3 scripts/export-web.py` from the app root to regenerate the binary samples from the native Swift procedural generators. Assets contain points, normals, articulation parameters and procedural surface materials, never rendered frames or photographs. Each model loads on demand and is cached for the session.

Run `python3 -m http.server 8765 --directory website --bind 127.0.0.1` from the app root and open http://127.0.0.1:8765/glph/.

WebGL 2 renders all occupied character cells in one instanced draw call on black. The atlas and framebuffer use integer device pixels and nearest, unfiltered texel fetches. Simulation runs at 15 fps with independent animation speed. Hidden tabs and pause stop the scheduler; reduced motion starts paused. Resize and context restoration rebuild the atlas at the actual screen scale.

No external fonts, analytics, libraries, movie files or API keys are required. macOS Menlo matches the native font; other platforms use their local monospace fallback.

UI guidance adapted from unslop by Damir Sokolovsky (@heydamir), CC BY 4.0: https://heydamir.design/unslop
