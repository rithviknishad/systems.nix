// The gas behind the stars on /apps/, and the lit edge of the planet the
// machines stand on: one fragment shader on a half-size canvas. Purely
// decoration. Without WebGL the section's own Backdrop shows instead, and on
// a machine too slow for it the last frame is simply kept.

const VERT = "attribute vec2 a;void main(){gl_Position=vec4(a,0.,1.);}";
const FRAG = `
precision highp float;
uniform vec2 uSize;      // CSS pixels
uniform float uPx;       // canvas pixels per CSS pixel
uniform float uT;
uniform vec2 uShift;     // camera drift, CSS pixels
uniform vec3 uLimb;      // planet centre x, y and radius, CSS pixels
uniform vec2 uCore;      // where the gas is thickest
uniform vec3 uBg, uDeep, uMid, uHi, uRim;

float hash(vec2 p){ vec3 q = fract(vec3(p.xyx) * .1031); q += dot(q, q.yzx + 33.33); return fract((q.x + q.y) * q.z); }
float noise(vec2 p){
  vec2 i = floor(p), f = fract(p);
  f = f*f*f*(f*(f*6.-15.)+10.);
  return mix(mix(hash(i), hash(i+vec2(1.,0.)), f.x), mix(hash(i+vec2(0.,1.)), hash(i+vec2(1.,1.)), f.x), f.y);
}
float fbm(vec2 p){
  float v = 0., a = .5;
  mat2 r = mat2(.8, .6, -.6, .8);
  for (int i = 0; i < 5; i++) { v += a * noise(p); p = r * p * 2.03 + 11.7; a *= .5; }
  return v;
}
void main(){
  vec2 p = vec2(gl_FragCoord.x, uSize.y * uPx - gl_FragCoord.y) / uPx;
  vec2 q = (p - uCore + uShift) / 560.;
  // A band of gas across the sky, like the Milky Way, bent by its own noise.
  vec2 b = vec2(q.x*.88 + q.y*.47, -q.x*.47 + q.y*.88);
  float t = uT * .010;
  vec2 w = vec2(fbm(b*1.1 + vec2(0., t)), fbm(b*1.1 + vec2(5.2, 1.3 - t)));
  vec2 w2 = vec2(fbm(b*1.5 + 2.4*w + vec2(1.7, 9.2) + t), fbm(b*1.5 + 2.4*w + vec2(8.3, 2.8) - t));
  float n = fbm(b*1.4 + 2.6*w2);
  float across = b.y + (w.x - .5) * .9;
  float band = exp(-across*across*1.9) * exp(-b.x*b.x*.16);
  float gas = smoothstep(.36, .86, n) * band;
  float wisps = pow(smoothstep(.45, .95, n + .25*(w2.x-.5)), 2.) * band;
  float dust = smoothstep(.48, .78, fbm(b*2.7 + w2*1.7 + 20.)) * band;
  vec3 c = uBg;
  c += uDeep * band * .60;
  c += uMid * gas * gas * .46;
  c += uHi * wisps * .17;
  c *= 1. - dust * .74;

  // The planet: sunrise glow outside its edge, near-black inside.
  float d = distance(p, uLimb.xy) - uLimb.z;
  float sun = exp(-pow((p.x - uSize.x*.66) / (uSize.x*.34 + 120.), 2.));
  float lit = .22 + .78*sun;
  float air = exp(-max(d,0.)/16.)*.75 + exp(-max(d,0.)/64.)*.34 + exp(-max(d,0.)/190.)*.14*sun;
  vec3 airC = mix(uMid, uRim, clamp(exp(-max(d,0.)/12.)*lit*1.1, 0., 1.));
  c += airC * air * lit;
  float inside = smoothstep(1.2, -1.2, d);
  vec3 ground = uBg + uDeep * exp(d/70.) * .55 * lit;
  c = mix(c, ground, inside);
  // A little noise so the dark gradients don't band.
  c += (hash(gl_FragCoord.xy + fract(uT)) - .5) / 200.;
  gl_FragColor = vec4(c, 1.);
}`;

export interface NebulaView {
  w: number;
  h: number;
  t: number;
  shift: [number, number];
  limb: [number, number, number];
  core: [number, number];
}

const rgb = (hex: string): [number, number, number] => {
  const h = hex.trim().replace("#", "");
  const n = parseInt(h.length === 3 ? [...h].map((c) => c + c).join("") : h, 16);
  return [((n >> 16) & 255) / 255, ((n >> 8) & 255) / 255, (n & 255) / 255];
};

export function createNebula(canvas: HTMLCanvasElement, token: (name: string) => string) {
  const gl = canvas.getContext("webgl", { antialias: false, alpha: false, powerPreference: "low-power" });
  if (!gl) return null;
  const compile = (type: number, src: string) => {
    const s = gl.createShader(type)!;
    gl.shaderSource(s, src);
    gl.compileShader(s);
    return s;
  };
  const prog = gl.createProgram()!;
  gl.attachShader(prog, compile(gl.VERTEX_SHADER, VERT));
  gl.attachShader(prog, compile(gl.FRAGMENT_SHADER, FRAG));
  gl.linkProgram(prog);
  if (!gl.getProgramParameter(prog, gl.LINK_STATUS)) return null;
  gl.useProgram(prog);
  gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
  gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
  const a = gl.getAttribLocation(prog, "a");
  gl.enableVertexAttribArray(a);
  gl.vertexAttribPointer(a, 2, gl.FLOAT, false, 0, 0);
  const u = (n: string) => gl.getUniformLocation(prog, n);
  const loc = { size: u("uSize"), px: u("uPx"), t: u("uT"), shift: u("uShift"), limb: u("uLimb"), core: u("uCore") };
  // Colours come from the site's tokens, so a new ramp recolours the sky too.
  for (const [name, tok] of [["uBg", "--ink-scene"], ["uDeep", "--e950"], ["uMid", "--e700"], ["uHi", "--e300"], ["uRim", "--e200"]]) {
    gl.uniform3fv(u(name), rgb(token(tok)));
  }
  const px = 0.5;
  let lost = false;
  canvas.addEventListener("webglcontextlost", () => (lost = true));
  return {
    draw(v: NebulaView) {
      if (lost) return;
      const w = Math.max(1, Math.round(v.w * px));
      const h = Math.max(1, Math.round(v.h * px));
      if (canvas.width !== w || canvas.height !== h) {
        canvas.width = w;
        canvas.height = h;
      }
      gl.viewport(0, 0, w, h);
      gl.uniform2f(loc.size, v.w, v.h);
      gl.uniform1f(loc.px, px);
      gl.uniform1f(loc.t, v.t);
      gl.uniform2f(loc.shift, v.shift[0], v.shift[1]);
      gl.uniform3f(loc.limb, v.limb[0], v.limb[1], v.limb[2]);
      gl.uniform2f(loc.core, v.core[0], v.core[1]);
      gl.drawArrays(gl.TRIANGLES, 0, 3);
    },
  };
}
