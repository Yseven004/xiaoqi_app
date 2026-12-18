#include <flutter/runtime_effect.glsl>

// Local canvas size, elapsed seconds in a 20 s cycle, and direct light level.
uniform vec2 size;
uniform float seconds;
uniform float sunlight;
// Each impulse contains position in scene coordinates, spread and strength.
uniform vec4 puff0;
uniform vec4 puff1;
uniform vec4 puff2;
uniform vec4 puff3;
uniform vec4 puff4;
uniform vec4 puff5;
uniform sampler2D depths;
uniform sampler2D moisture;
uniform sampler2D daylight;
out vec4 fragColor;

const vec2 extent = vec2(390.0, 844.0);
float bell(float x) { return exp(-x*x); }

// Three independent ray-integrated optical depths: far cloud, near cloud,
// fine suspended water. 160 time slices packed in 16 columns and 10 rows.
vec3 depthFrame(vec2 pos, float frame) {
  vec2 cell = vec2(mod(frame, 16.0), floor(frame / 16.0));
  vec2 uv = clamp(pos / extent, vec2(0.5)/vec2(144.,312.), 1.0-vec2(0.5)/vec2(144.,312.));
  return texture(depths, (cell+uv)/vec2(16.,10.)).rgb;
}
vec3 depthAt(vec2 p) {
  float k = seconds*8.0;
  float f = floor(k);
  return mix(depthFrame(p,f),depthFrame(p,mod(f+1.0,160.0)),fract(k));
}
// Periodic 96^3 humidity field. The volume turns over as it travels;
// fine droplets are sampled at different heights and wind speeds.
float slice(vec2 uv,float z) {
  vec2 cell=vec2(mod(z,12.0),floor(z/12.0));
  return texture(moisture,(cell+uv)/vec2(12.0,8.0)).r;
}
float mist(vec3 p) {
  vec3 q=fract(p);
  vec2 uv=(q.xy*95.0+.5)/96.0;
  float z=q.z*96.0;
  return mix(slice(uv,floor(z)),slice(uv,mod(floor(z)+1.,96.)),fract(z))-.5;
}
// A tap displaces water outwards. Local shear breaks up the rim as the
// pressure wave expands. The same impulse works anywhere along a drag.
vec3 impulse(vec2 p,vec4 tap,vec2 shear) {
  if (tap.w<=0.0) return vec3(0.0);
  vec2 d=p-tap.xy;
  vec2 q=(d+shear*min(length(d)*.27,9.0))*vec2(.86,1.13)/tap.z;
  float w=tap.w*exp(-1.47*dot(q,q));
  return vec3(d+.105*vec2(-d.y,d.x),1.0)*w;
}
float wave(vec2 p,vec2 center,vec2 radius,float angle) {
  vec2 d=(p-center)/radius;
  float q=dot(d,d);
  return exp(-q)*sin(angle-.85*q);
}
float randomCell(vec2 p) {
  vec3 x=fract(p.xyy*vec3(.1031,.1030,.0973));
  x+=dot(x,x.zyx+33.33);
  return fract((x.x+x.y)*x.z);
}
float motes(vec2 p,float angle) {
  vec2 s=p/61.0+vec2(.44*sin(angle-.6),.52*cos(2.0*angle));
  float h=randomCell(floor(s));
  vec2 drift=.29*vec2(sin(44.0*h+angle*2.),cos(37.0*h-angle*3.));
  float dist=length((fract(s)-.5-drift)*61.);
  return (bell(dist/(.45+h*.47))+.15*bell(dist/2.35))*smoothstep(.67,.97,h);
}

void main() {
  vec2 uv = FlutterFragCoord().xy/size;
  vec2 p=uv*extent;
  // On wide screens expose a shallower column of the cloud field.
  float tall=clamp(.54*size.y/size.x,.47,1.0);
  vec2 field=vec2(p.x,(p.y-392.0)*tall+392.0);
  float t=seconds/20.;
  float a=6.2831853*t;
  vec2 v=vec2(cos(2.*a),sin(2.*a));
  vec3 force=vec3(0.);
  bool disturbed=puff0.w+puff1.w+puff2.w+puff3.w+puff4.w+puff5.w>0.0;
  if(disturbed) {
    vec2 shear=vec2(sin(.047*p.y+.023*p.x-2.*a)+.55*sin(.119*p.x+3.*a),
                     cos(.049*p.x-.023*p.y-a)+.53*sin(.091*p.y+4.*a));
    force=impulse(p,puff0,shear)+impulse(p,puff1,shear)+impulse(p,puff2,shear)
         +impulse(p,puff3,shear)+impulse(p,puff4,shear)+impulse(p,puff5,shear);
  }
  vec2 shift=force.xy*inversesqrt(1.+dot(force.xy,force.xy)/2370.);
  float dry=1.-exp(-1.52*force.z);
  vec2 farPoint=field-.51*shift;
  vec2 nearPoint=field-1.16*shift;
  vec3 volume=depthAt(farPoint);
  if(disturbed) volume.gb=depthAt(nearPoint).gb;

  float supply = wave(field,vec2(92.,125.)+v*38.,vec2(165.,105.),4.*a+.36)
             + wave(field,vec2(339.,235.)-v.yx*32.,vec2(143.,145.),3.*a-1.86)
             + wave(field,vec2(68.,372.)+vec2(29.,-28.)*v.yx,vec2(132.,146.),4.*a+2.14)
             + wave(field,vec2(289.,542.)-v*40.,vec2(170.,123.),5.*a+.91)
             + wave(field,vec2(84.,722.)-v.yx*43.,vec2(209.,152.),3.*a-2.1);
  float drift=t+.056*sin(a+.33)+.021*sin(2.*a+.62)+.008*sin(3.*a+.4);
  vec2 pos=nearPoint+nearPoint.yx*vec2(.138,.18);
  vec3 cell=vec3(pos/vec2(165.4,157.),.17*sin(a)+.04*volume.b);
  cell.xy+=vec2(-4.*drift+.1*sin(2.*a+nearPoint.y*.008),
                .11*sin(a)+.068*sin(3.*a+nearPoint.x*.012));
  float core=mist(cell+.066*volume.gbr);
  float tuft=mist(cell.yzx*3.+.163+.17*core);
  float fibre=mist(cell.zxy*8.+.105+.16*tuft+.13*core);
  float lace=mist(cell*17.+.284+fibre*.203);
  vec2 flo=vec2(nearPoint.x+.29*nearPoint.y,nearPoint.y-.28*nearPoint.x)/340.;
  float spray=mist(vec3(flo+vec2(-2.*t-.052*sin(a),.07*v.y),.15+.11*sin(a)));
  float cirrus=mist(vec3(flo*vec2(.84,3.1)+vec2(-2.*t,.11*v.x),.16+.12*v.y)+.09*spray);
  float humid=exp(.42*supply+.14*spray);
  float water=(.79+.17*smoothstep(390.,812.,p.y))*humid;
  vec3 density=1.0-pow(max(vec3(.001),1.0-volume),vec3(.89*water,.9*water,.8*humid));
  float grow=.93*core+.56*tuft+.28*fibre+.15*lace;
  float hi=density.r+density.r*(1.-density.r)*(.35*tuft+.43*spray+.29*fibre);
  float lo=density.g+density.g*(1.-density.g)*grow*1.14;
  hi=clamp(hi,0.,1.)*(1.-.88*dry);
  lo=clamp(lo,0.,1.)*(1.-.99*dry);
  float haze=density.b*(1.-dry);
  float wisps=smoothstep(-.13,.33,cirrus+.08*supply);
  float fine=smoothstep(-.04,.37,spray+.12*volume.g+.065*supply-.09);
  float gauze=(.205*fine+.148*wisps+.115*wisps*haze)*(1.-dry);

  vec3 sky=mix(vec3(.253,.613,.930),vec3(.579,.825,.986),smoothstep(-60.,910.,p.y));
  sky+=vec3(.053,.020,.008)*bell((p.x-34.)/239.)*bell((p.y-283.)/350.);
  vec2 ray=vec2(.787,.617);
  vec3 n=depthAt(nearPoint-ray*15.);
  vec3 d=depthAt(farPoint-ray*42.);
  float shadow=.53*n.g+.29*d.g+.18*n.r;
  float canopy=.50*n.r+.34*d.r+.16*d.g;
  vec3 cold=vec3(.774,.869,.982);
  vec3 farCol=mix(vec3(1.028,1.034,1.045),cold,.72*canopy);
  vec3 nearCol=mix(vec3(1.063,1.054,1.059),cold,.85*shadow);
  vec3 c=mix(mix(sky,farCol,hi),nearCol,lo);
  float fringe=clamp(4.*(lo*(1.-lo)+.8*hi*(1.-hi)),0.,1.);
  float ridge=clamp((hi-n.r)*.91+(lo-n.g)*.71,0.,1.);
  c+=vec3(.106,.084,.044)*(tuft*.64+fibre*.53+lace*.24)*fringe;
  c=mix(c,vec3(.982,.993,1.),.036+.028*uv.y+.38*haze);
  c+=vec3(.098,.067,.036)*ridge;

  // Direct daylight is separate from the cloud data, including at t = 0.
  // The glow develops first at the opening, then reaches the lower banks.
  vec2 delta=p-vec2(45.,107.);
  float along=dot(delta,ray);
  float side=dot(delta,vec2(-ray.y,ray.x));
  float fall=smoothstep(0.,410.,along);
  float propagation=smoothstep(2.32+1.51*fall,6.93+.77*fall,seconds);
  float direct=sunlight;
  if(seconds<7.71) direct*=propagation/max(.001,smoothstep(2.32,6.93,seconds));
  float width=58.+max(0.,along)*.19;
  float spread=bell((side+3.+4.*spray)/width)*bell((along-31.)/344.);
  float halo=bell((side-4.)/166.)*bell((along-73.)/326.);
  float coreRay=bell((side-1.8+3.*spray-5.*d.r)/(22.+.102*max(0.,along)));
  float shaft=bell((side-5.)/(54.+.104*max(0.,along)));
  float strength=direct*shaft*bell((along-44.)/401.);
  float scatter=direct*coreRay*bell((along-44.)/401.);
  float sun=direct*(.69*spread+.24*halo)*clamp(1.-.28*shadow-.16*lo+.18*hi,.58,1.);
  c=mix(c,vec3(1.051,.982,.924),.69*sun);
  c+=vec3(.068,.028,.017)*halo*direct;
  c=mix(c,vec3(.989,.991,1.026)+sun*vec3(.092,.022,-.021),gauze);

  vec2 at=uv-vec2(7.*spray+3.*v.x,6.*tuft+4.*v.y)/extent;
  vec3 lit=texture(daylight,at).rgb;
  vec2 q=at-vec2(22.*sin(2.*a+.28)+11.*sin(3.*a),17.*cos(3.*a+uv.x*2.))/extent;
  vec2 feather=vec2(.014,.006);
  vec3 silk=texture(daylight,q).rgb-.5*(texture(daylight,q+feather).rgb+texture(daylight,q-feather).rgb);
  c+=silk*(.84+.74*lo)*(1.-dry);
  c=mix(c,lit,min(.84,.52*strength+.23*direct*halo+.11*scatter)*(.98-.15*fine));
  c-=vec3(.054,.044,.009)*(1.-coreRay)*strength;
  c+=vec3(.079,.062,.032)*scatter*(.97-.30*n.g);
  float shell=direct*clamp(ridge+4.5*silk.r,0.,1.)*(.72*halo+.39*spread)*(1.-dry);
  vec3 iridescent=vec3(.063,.014,.047)+vec3(.064,.035,.053)*cos(vec3(0.,2.1,4.1)+spray*3.75+tuft*1.45+p.x*.063+p.y*.028);
  c+=iridescent*shell;
  c+=vec3(.218,.173,.124)*motes(p-shift*.36,a)*smoothstep(.13,.52,sun);
  c-=.63*max(0.,max(max(c.r,c.g),c.b)-1.);
  fragColor=vec4(clamp(c,0.,1.),1.0);
}
