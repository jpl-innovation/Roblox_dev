import re, math, sys
src = open(sys.argv[1], encoding='utf-8').read()
def P(x,y,z,kind=None): return (x,y,z,kind)
def Join(*ls): return [p for l in ls for p in l]
def Descent(z):
    return [P(512,160,z),P(384,144,z),P(320,144,z),P(192,112,z),P(128,112,z),P(0,80,z),P(-64,80,z),P(-192,48,z),P(-256,48,z),P(-384,16,z),P(-608,16,z)]
subs = {'DEPOT.X, DEPOT.Y, DEPOT.Z':'736,160,32','TRUCK_END.X, TRUCK_END.Y, TRUCK_END.Z':'-608,16,-736',
        'LOW_DOCK.X, LOW_DOCK.Y, LOW_DOCK.Z':'-480,16,608','HIGH_DOCK.X, HIGH_DOCK.Y, HIGH_DOCK.Z':'608,160,608'}
def py(t):
    for k,v in subs.items(): t=t.replace(k,v)
    t=re.sub(r'--[^\n]*','',t)
    return t.replace('{','[').replace('}',']')
START=[P(736,160,32),P(672,160,32)]
r = src[src.index('local ROUTES = {')+len('local ROUTES = '):src.index('-- Roads that are no truck route')]
ROUTES = eval(py(r).strip())
lines=[]
for m in re.finditer(r'Name = "(\w+)", Points = \{(.*?)\} \}', src):
    lines.append((m.group(1), eval('['+py(m.group(2))+']')))
polys=[('Route%d'%(i+1),r) for i,r in enumerate(ROUTES)]+lines
segs=[]; bad=0
def i_is_corner(pts,p):
    i=pts.index(p)
    if i==0 or i==len(pts)-1: return True
    u=(pts[i][0]-pts[i-1][0],pts[i][2]-pts[i-1][2]); v=(pts[i+1][0]-pts[i][0],pts[i+1][2]-pts[i][2])
    return abs(u[0]*v[1]-u[1]*v[0])>1e-6
for name,pts in polys:
    for i in range(len(pts)-1):
        a,b=pts[i],pts[i+1]
        run=math.hypot(b[0]-a[0],b[2]-a[2]); g=abs(b[1]-a[1])/run
        segs.append((a,b,name))
        if g>0.27: print('STEEP',name,a,b,round(math.degrees(math.atan(g)),1)); bad+=1
    for p in pts:
        if (p[0]%64!=32 or p[2]%64!=32) and i_is_corner(pts,p):
            if name not in ('OnRamp',): print('OFFGRID',name,p)
    for i in range(1,len(pts)-1):
        u=(pts[i][0]-pts[i-1][0],pts[i][2]-pts[i-1][2]); v=(pts[i+1][0]-pts[i][0],pts[i+1][2]-pts[i][2])
        cross=u[0]*v[1]-u[1]*v[0]
        if abs(cross)>1e-6 and (pts[i-1][1]!=pts[i][1] or pts[i+1][1]!=pts[i][1]): print('SLOPED CORNER',name,pts[i]); bad+=1
grades=[math.degrees(math.atan(abs(b[1]-a[1])/math.hypot(b[0]-a[0],b[2]-a[2]))) for a,b,_ in segs]
print('segments',len(segs),'max grade',round(max(grades),1))
def dist(p,a,b):
    ax,az,bx,bz=a[0],a[2],b[0],b[2]; dx,dz=bx-ax,bz-az
    t=max(0,min(1,((p[0]-ax)*dx+(p[1]-az)*dz)/(dx*dx+dz*dz)))
    return math.hypot(p[0]-ax-dx*t,p[1]-az-dz*t)
layout=open(sys.argv[2],encoding='utf-8').read()
GZ=[float(v) for v in re.search(r'GARAGE_Z = \{([^}]*)\}',layout).group(1).split(',')]
# Garage footprint (Side = 1): x from the street edge (X0+46) to the Lot pad's back (X0+127);
# z from the crusher's far side (LotArea centre zc-8, half 27, gap 1, Raea's crusher up to 19.8
# deep) to the GarageDecade model's end (64.1 long, centred on zc-8).
GARAGES=[(x0+46,x0+128,zc-8-27-1-19.8,zc-8+32.05) for x0 in (-128,64) for zc in GZ]
for i,a in enumerate(GARAGES):
    for b in GARAGES[i+1:]:
        if a[0]<b[1] and b[0]<a[1]:
            gap=max(b[2]-a[3],a[2]-b[3])
            if gap<4: print('GARAGES OVERLAP',a,b,round(gap,1)); bad+=1
            else: print('garage gap',round(gap,2)) if a[0]==b[0] and abs(GARAGES.index(b)-i)==1 else None
def overlap(a,b): return a[0]<b[1]-0.01 and b[0]<a[1]-0.01 and a[2]<b[3]-0.01 and b[2]<a[3]-0.01
kz=float(re.search(r'KICKER_AT = Vector3.new\((-?[\d.]+), [\d.]+, (-?[\d.]+)\)',src).group(2))
gz=float(re.search(r'GRAVEL_AT = Vector3.new\((-?[\d.]+), [\d.]+, (-?[\d.]+)\)',src).group(2))
FEATURES=[('KickerLane',-128,0,kz-9,kz+9),('Gravel',192,256,gz-14,gz+14),('Outcrop',128,320,384,448),
          ('Ravine',448,512,192,768),('Stream',-768,768,704,768)]
for g in GARAGES:
    for f in FEATURES:
        if overlap(g,f[1:]): print('GARAGE vs',f[0],g); bad+=1
    for a,b,name in segs:
        h=32 if (a[1]!=b[1] or a[0]%64 or a[2]%64) and a[1]!=b[1] else 14
        rect=(min(a[0],b[0])-h,max(a[0],b[0])+h,min(a[2],b[2])-h,max(a[2],b[2])+h)
        if overlap(g,rect): print('GARAGE vs ROAD',name,a[:3],b[:3],g); bad+=1
print('garages',[(round(g[2],1),round(g[3],1)) for g in GARAGES[:4]])
sp = src[src.index('local SPOTS = {'):src.index('local BUILDINGS')]
for kind,r in [('CrateSpot',1.5),('HeapSpot',6),('WreckSpot',10),('DropZone',22)]:
    block=sp[sp.index(kind+' = {'):]
    block=block[:block.index(chr(10)+chr(9)+'},')] if kind!='DropZone' else block[:block.index(chr(10))]
    spots=[(int(x),int(z)) for x,z in re.findall(r'\{ (-?\d+), (-?\d+) \}',block)]
    for s in spots:
        for a,b,name in segs:
            raised = a[1]!=b[1]
            d=dist(s,a,b); lim=(32 if raised else 14)+r
            if d<lim: print('SPOT NEAR ROAD',kind,s,name,a[:3],b[:3],round(d,1)); bad+=1
        # garages: footprints x shelfX0+32+14 .. +77+50, z zc-40..zc+20
        for g in GARAGES:
            if g[0]-r<s[0]<g[1]+r and g[2]-r<s[1]<g[3]+r: print('SPOT IN GARAGE',kind,s,g); bad+=1
        if 448<=s[0]<512 and s[1]>=192-r: print('SPOT IN RAVINE',kind,s); bad+=1
        if s[1]>704-r: print('SPOT IN STREAM',kind,s); bad+=1
        if 192-r<s[0]<320+r and 384-r<s[1]<448+r: print('SPOT IN OUTCROP',kind,s); bad+=1
        if -690-r<s[0]<-640+r and -60-r<s[1]<60+r: print('SPOT IN SCRAPYARD',kind,s); bad+=1
        if any(abs(s[0]-o[0])<o[2]+r and abs(s[1]-o[1])<o[3]+r for o in [(224,-160,32,12),(-119,-160,9,7),(-480,608,20,20),(608,608,20,20),(736,32,32,32)]): print('SPOT ON FEATURE',kind,s); bad+=1
    print(kind,len(spots))
print('problems',bad)
seen=set(); total=0; pieces=0
for a,b,_ in segs:
    k=tuple(sorted([a[:3],b[:3]]))
    if k in seen: continue
    seen.add(k); L=math.dist(a[:3],b[:3]); total+=L; pieces+=math.ceil(L/64)+1
route_pts=0
for name,pts in polys[:4]:
    route_pts+=sum(math.dist(pts[i][:3],pts[i+1][:3]) for i in range(len(pts)-1))/8
print('unique road length',round(total),'road pieces ~',pieces,'route markers ~',round(route_pts))
