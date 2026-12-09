// Score paired vertical walls, then horizontal edges inside those walls.
function measureBottle(data,w,h) {
  if(w<40||h<60)return null;
  const gray=new Float32Array(w*h);
  for(let i=0;i<gray.length;i++)gray[i]=(data[4*i]+2*data[4*i+1]+data[4*i+2])/4;
  const walls=new Float32Array(w);
  for(let x=2;x<w-2;x++){
    for(let y=Math.floor(h*.32);y<h*.78;y+=2){
      walls[x]+=Math.min(35,Math.abs(gray[y*w+x-2]-gray[y*w+x+2]));
    }
  }
  let left=0,right=0,best=0;
  for(let a=3;a<w*.7;a+=2)for(let b=a+Math.max(14,Math.floor(w*.14));b<Math.min(w-3,a+w*.79);b+=2){
    const score=Math.min(walls[a],walls[b])*(1-Math.abs((a+b)/w-1)*.55);
    if(score>best){best=score;left=a;right=b}
  }
  if(best<h*.8)return null;
  const span=right-left,center=Math.round((left+right)/2);
  function edge(y,x){return gray[(y+2)*w+x]-gray[(y-2)*w+x]}
  const scores=new Float32Array(h);
  for(let y=3;y<h-3;y++){
    let inside=0,n=0,outside=0,m=0;
    for(let x=Math.ceil(left+.12*span);x<right-.12*span;x+=2){inside+=edge(y,x);n++}
    for(let k=4;k<span*.35+5;k+=2)for(const x of [left-k,right+k])if(x>=0&&x<w){outside+=edge(y,x);m++}
    scores[y]=Math.max(0,Math.abs(inside/n)-.75*Math.abs(outside/Math.max(1,m)));
  }
  function peak(from,to){let y=Math.ceil(from);for(let j=y+1;j<=to;j++)if(scores[j]>scores[y])y=j;return y}
  const top=peak(3,h*.35),base=peak(h*.66,h-4);
  const pad=Math.max(5,Math.round((base-top)*.024));
  const surface=peak(top+pad,base-pad);
  let rival=0;
  for(let y=top+pad;y<=base-pad;y++)if(Math.abs(y-surface)>pad)rival=Math.max(rival,scores[y]);
  return {top,base,center,surface,clear:scores[top]>15&&scores[base]>15&&scores[surface]>14&&scores[surface]>1.45*rival};
}
