const el=id=>document.getElementById(id),ctx=el('view').getContext('2d',{willReadFrequently:true}),cv=el('view');
let state={cap:0,left:0,logs:[]},img,bottom,topY,xCenter;
try {
  const saved=JSON.parse(localStorage.getItem('waterline1'));
  if(saved && Array.isArray(saved.logs))state=saved;
} catch {
  // Embedded previews can restrict browser storage.
}
if(state.cap>0){
  state.cap=Math.max(1,Math.round(state.cap));
  state.left=Math.min(state.cap,Math.max(0,Math.round(state.left)));
}
if(state.goal>0)state.goal=Math.max(1,Math.round(state.goal));
const fmt=Math.round,day=t=>new Date(t).toDateString();
// Older logs have no refill markers. Recover the current fill only when
// the newest entries account for the drop in the saved bottle level.
if(!state.fill){
  state.fill=1;
  const used=state.cap-state.left;
  let amount=0;
  for(let index=state.logs.length-1;index>=0&&amount<used;index--){
    amount+=fmt(state.logs[index].oz);
    if(amount===used){
      for(const drink of state.logs.slice(index)){
        drink.fill=state.fill;
        drink.bottleOz=fmt(drink.oz);
      }
    }
  }
}
function persist(){try { localStorage.setItem('waterline1',JSON.stringify(state)) } catch {} render()}
function render(){renderBottlePreview();const now=Date.now(),rows=state.logs.filter(r=>day(r.time)===day(now));const total=rows.reduce((sum,reading)=>sum+fmt(reading.oz),0);
  el('total').textContent=total;
  renderGoal(total);el('setup').hidden=!!state.cap;el('empty').hidden=!!rows.length;if(!el('edit-reading').open&&!el('delete-reading').open){
  renderDrinkRows(rows);
}}
function renderDrinkRows(rows){
  el('log').replaceChildren(...rows.sort((first,second)=>second.time-first.time).map(renderReading));
}
function renderReading(reading){
  const row=document.createElement('li');
  const summary=document.createElement('span');
  summary.className='reading-summary';
  summary.innerHTML='<span><svg class="drink-bottle-icon" viewBox="0 0 20 26" aria-hidden="true"><path d="M8 2h4v3H8zM8.5 5v3c0 2-3.5 2-3.5 5v9a2 2 0 0 0 2 2h6a2 2 0 0 0 2-2v-9c0-3-3.5-3-3.5-5V5M5 16h10"/></svg><span></span></span><span><svg class="drink-clock-icon" viewBox="0 0 20 20" aria-hidden="true"><circle cx="10" cy="10" r="8"/><path d="M10 6v4l3 2"/></svg><time></time></span>';
  summary.firstElementChild.lastElementChild.textContent=fmt(reading.oz)+' fl oz';
  const time=summary.querySelector('time');
  const date=new Date(reading.time);
  time.dateTime=date.toISOString();
  time.textContent=date.toLocaleTimeString([],{hour:'numeric',minute:'2-digit'});
  const actions=document.createElement('div');
  actions.className='reading-actions';
  function button(label,action){
    const control=document.createElement('button');
    control.type='button';
    control.className='sub';
    control.textContent=label;
    control.onclick=action;
    return control;
  }
  const edit=button('Edit',()=>openEditReading(reading));
  const remove=button('×',()=>openDeleteReading(reading));
  remove.setAttribute('aria-label','Delete reading');
  actions.append(edit,remove);
  row.append(summary,actions);
  return row;
}

const editReadingDialog=el('edit-reading');
const deleteReadingDialog=el('delete-reading');
let selectedReading;
let originalReadingTime;
function openEditReading(reading){
  selectedReading=reading;
  const date=new Date(reading.time);
  originalReadingTime=[date.getHours(),date.getMinutes()].map(part=>String(part).padStart(2,'0')).join(':');
  el('edit-reading-amount').value=fmt(reading.oz);
  el('edit-reading-time').value=originalReadingTime;
  editReadingDialog.showModal();
}
function openDeleteReading(reading){
  selectedReading=reading;
  const time=new Date(reading.time).toLocaleTimeString([],{hour:'numeric',minute:'2-digit'});
  el('delete-reading-summary').textContent=fmt(reading.oz)+' fl oz · '+time;
  deleteReadingDialog.showModal();
}
el('cancel-edit-reading').onclick=()=>editReadingDialog.close();
el('cancel-delete-reading').onclick=()=>deleteReadingDialog.close();
el('edit-reading-form').onsubmit=event=>{
  event.preventDefault();
  const oz=el('edit-reading-amount').valueAsNumber;
  const time=el('edit-reading-time').value;
  if(!selectedReading||!Number.isInteger(oz)||oz<1||!time)return;
  if(time!==originalReadingTime){
    const date=new Date(selectedReading.time);
    const [hours,minutes]=time.split(':').map(Number);
    selectedReading.time=date.setHours(hours,minutes,0,0);
  }
  selectedReading.oz=oz;
  editReadingDialog.close();
  persist();
};
el('confirm-delete-reading').onclick=()=>{
  const index=state.logs.indexOf(selectedReading);
  if(index<0)return;
  const [deleted]=state.logs.splice(index,1);
  if(deleted.fill===state.fill){
    state.left=Math.min(state.cap,state.left+deleted.bottleOz);
  }
  closeManual();
  deleteReadingDialog.close();
  persist();
};

el('form').onsubmit=e=>{e.preventDefault();state.cap=state.left=Number(el('capacity').value);persist()};
el('take-photo').onclick=()=>{closeManual();el('photo').click()};
let refillCapacity;
function selectRefillCapacity(capacity){
  refillCapacity=capacity;
  el('refill-size').textContent=fmt(capacity)+' fl oz';
  el('refill-options').hidden=true;
  el('refill-size').setAttribute('aria-expanded','false');
  el('custom-size-label').hidden=true;
}
el('refill').onclick=()=>{
  closeManual();
  selectRefillCapacity(state.cap);
  el('refill-description').textContent=fmt(state.left)+' fl oz remaining.';
  el('refill-confirm').showModal();
};
el('refill-size').onclick=()=>{
  const options=el('refill-options');
  options.hidden=!options.hidden;
  el('refill-size').setAttribute('aria-expanded',String(!options.hidden));
  if(options.hidden)el('custom-size-label').hidden=true;
};
for(const preset of el('refill-options').querySelectorAll('[data-capacity]')){
  preset.onclick=()=>{
    selectRefillCapacity(Number(preset.dataset.capacity));
    el('refill-size').focus();
  };
}
el('refill-other').onclick=()=>{
  el('custom-size-label').hidden=false;
  el('custom-size').value=refillCapacity;
  el('custom-size').focus();
};
el('cancel-full').onclick=()=>el('refill-confirm').close();
el('confirm-full').onclick=()=>{
  if(!el('custom-size-label').hidden){
    const custom=el('custom-size');
    if(!custom.reportValidity())return;
    refillCapacity=custom.valueAsNumber;
  }
  state.fill++;
  state.cap=state.left=refillCapacity;
  el('refill-confirm').close();
  persist();
};
el('photo').onchange=async e=>{const file=e.target.files[0];if(!file)return;const url=URL.createObjectURL(file);try{img=new Image();img.src=url;await img.decode();const scale=Math.min(1,760/Math.max(img.width,img.height));cv.width=Math.max(1,Math.round(img.width*scale));cv.height=Math.max(1,Math.round(img.height*scale));bottom=topY=null;draw();el('adjust').hidden=true;el('review').hidden=false;scan();render();if(!el('review').hidden)el('review').scrollIntoView()}catch{alert('Could not read that photo. Try a JPEG or take another picture.')}finally{URL.revokeObjectURL(url);e.target.value=''}};
function draw(){el('waterline-handle').hidden=topY==null;ctx.drawImage(img,0,0,cv.width,cv.height);if(bottom==null)return;const line=(y,c)=>{ctx.strokeStyle=c;ctx.lineWidth=3;ctx.beginPath();ctx.moveTo(Math.max(0,xCenter-cv.width*.12),y);ctx.lineTo(Math.min(cv.width,xCenter+cv.width*.12),y);ctx.stroke()};line(bottom,'#fff');if(topY!=null){line(topY,'#fff');line(bottom-(bottom-topY)*el('level').value/1000,'#ffcc56')}}
cv.onclick=e=>{const rect=cv.getBoundingClientRect(),y=Math.min(cv.height-1,Math.floor((e.clientY-rect.top)*cv.height/rect.height));if(bottom===null){bottom=y;xCenter=Math.floor((e.clientX-rect.left)*cv.width/rect.width);draw();el('hint').textContent='Now tap the height of the water when full.';return}if(topY!==null)return;if(bottom-y<12){el('hint').textContent='Tap the full level above the bottom.';return}topY=y;ctx.drawImage(img,0,0,cv.width,cv.height);const pixels=ctx.getImageData(0,0,cv.width,cv.height).data;let best=-1,edge=y;for(let row=y+2;row<bottom-2;row++){let score=0;for(let x=Math.max(0,xCenter-12);x<=Math.min(cv.width-1,xCenter+12);x++){let a=4*((row-2)*cv.width+x),b=a+16*cv.width;score+=Math.abs((pixels[a]+pixels[a+1]+pixels[a+2])-(pixels[b]+pixels[b+1]+pixels[b+2]))}if(score>best){edge=row;best=score}}el('level').value=1000*(bottom-edge)/(bottom-y);el('adjust').hidden=false;el('hint').textContent='Check the yellow line against the water surface.';update()};
function manualBounds(){
  bottom=topY=null;draw();el('adjust').hidden=true;
  el('hint').textContent='Tap the inside bottom near the center, then the full-fill height.';
}
el('bounds').onclick=manualBounds;
function scan(){
  const result=measureBottle(ctx.getImageData(0,0,cv.width,cv.height).data,cv.width,cv.height);
  if(!result){manualBounds();return}
  bottom=result.base;topY=result.top;xCenter=result.center;
  el('level').value=1000*(bottom-result.surface)/(bottom-topY);
  el('adjust').hidden=false;update();
  el('hint').textContent=result.clear?'':'Check the waterline before saving.';
}
function moveWaterline(event){
  const rect=cv.getBoundingClientRect();
  const photoY=(event.clientY-dragOffset-rect.top)*cv.height/rect.height;
  const fraction=(bottom-photoY)/(bottom-topY);
  el('level').value=Math.round(1000*Math.max(0,Math.min(1,fraction)));
  update();
}
const waterlineHandle=el('waterline-handle');
let dragOffset=0;
waterlineHandle.onpointerdown=event=>{
  if(!event.isPrimary||event.button!==0)return;
  const handleRect=waterlineHandle.getBoundingClientRect();
  dragOffset=event.clientY-(handleRect.top+handleRect.height/2);
  waterlineHandle.setPointerCapture(event.pointerId);
};
waterlineHandle.onpointermove=event=>{
  if(waterlineHandle.hasPointerCapture(event.pointerId))moveWaterline(event);
};
function remaining(){return fmt(state.cap*Number(el('level').value)/1000)}
function consumed(){return state.left-remaining()}
function update(){
  draw();
  const y=bottom-(bottom-topY)*el('level').value/1000;
  waterlineHandle.style.top=100*y/cv.height+'%';
  waterlineHandle.style.left=100*xCenter/cv.width+'%';
  const delta=fmt(consumed());
  const amountDrunk=Math.max(0,delta)+' fl oz drunk';
  el('waterline-ounces').textContent=amountDrunk;
  el('level').setAttribute('aria-valuetext',amountDrunk);
  el('save-drink').disabled=delta<=0;
}
function closeReview(){
  el('review').hidden=true;
  img=null;
  render();
}
function recordDrink(left){
  const oz=state.left-left;
  if(!(oz>0&&left>=0))return;
  state.logs.push({time:Date.now(),oz,fill:state.fill,bottleOz:oz});
  state.left=left;
  persist();
  closeReview();
}
el('level').oninput=update;
el('cancel').onclick=closeReview;
el('save-drink').onclick=()=>{
  if(topY!=null&&fmt(consumed())>0)recordDrink(remaining());
};
let selectedDate=new Date();
let calendarMonth=new Date(selectedDate.getFullYear(),selectedDate.getMonth(),1);
let manualLevel=null;
function closeManual(){
  manualLevel=null;
  renderBottlePreview();
}
function setManualLevel(level){
  manualLevel=Math.min(state.left,Math.max(0,Math.round(level)));
  renderBottlePreview();
}
el('open-manual').onclick=()=>{
  if(manualLevel!==null)return;
  setManualLevel(state.left);
  el('manual-line').focus({preventScroll:true});
};
el('cancel-manual').onclick=()=>{closeManual();el('open-manual').focus()};
el('save-manual').onclick=()=>{
  if(manualLevel===null||manualLevel>=state.left)return;
  const level=manualLevel;
  closeManual();
  recordDrink(level);
  el('open-manual').focus();
};
const manualLine=el('manual-line');
let manualOffset=0;
manualLine.onpointerdown=event=>{
  if(!event.isPrimary||event.button!==0)return;
  const target=manualLine.getBoundingClientRect();
  manualOffset=event.clientY-target.top-target.height/2;
  manualLine.setPointerCapture(event.pointerId);
};
manualLine.onpointermove=event=>{
  if(!manualLine.hasPointerCapture(event.pointerId))return;
  const art=el('bottle-art').getBoundingClientRect();
  const y=106*(event.clientY-art.top-manualOffset)/art.height;
  setManualLevel(state.cap*(102-y)/65);
};
manualLine.onkeydown=event=>{
  const levels={ArrowUp:manualLevel+1,ArrowRight:manualLevel+1,ArrowDown:manualLevel-1,ArrowLeft:manualLevel-1,Home:0,End:state.left};
  if(!Object.hasOwn(levels,event.key))return;
  event.preventDefault();
  setManualLevel(levels[event.key]);
};
function renderBottlePreview(){
  el('bottle-preview').hidden=!state.cap;
  const adjusting=manualLevel!==null;
  const level=manualLevel??state.left;
  const y=102-65*(state.cap?Math.min(1,Math.max(0,level/state.cap)):0);
  el('manual-drink').hidden=!adjusting;
  el('bottle').hidden=!state.cap||adjusting||!el('review').hidden;
  el('open-manual').setAttribute('aria-expanded',String(adjusting));
  manualLine.hidden=!adjusting;
  manualLine.style.top=100*y/106+'%';
  manualLine.setAttribute('aria-valuemin','0');
  manualLine.setAttribute('aria-valuemax',state.left);
  manualLine.setAttribute('aria-valuenow',level);
  const consumed=state.left-level;
  el('manual-amount').textContent=consumed+' fl oz drunk';
  el('save-manual').disabled=consumed<=0;
  el('bottle-fill').setAttribute('y',y);
  el('bottle-fill').setAttribute('height',102-y);
  el('bottle-line').setAttribute('d',level?'M10 '+y+'H54':'');
  el('bottle-level').textContent=fmt(level)+' fl oz left';
  el('bottle-label').textContent=fmt(level)+' of '+state.cap+' fluid ounces remaining';

}
function renderGoal(total){
  const met=Boolean(state.goal&&total>=state.goal);
  el('goal-summary').hidden=!state.goal;
  el('goal-target').toggleAttribute('hidden',met);
  el('goal-met').toggleAttribute('hidden',!met);
  el('goal-label').textContent=met?'Goal met · '+state.goal+' fl oz':'Goal '+(state.goal||0)+' fl oz';
}
function renderCalendar(){
  const grid=el('calendar');
  const totals=new Map();
  for(const reading of state.logs){
    const key=day(reading.time);
    totals.set(key,(totals.get(key)||0)+fmt(reading.oz));
  }
  grid.replaceChildren();
  el('month').textContent=calendarMonth.toLocaleDateString(undefined,{month:'long',year:'numeric'});
  for(const name of ['Sun','Mon','Tue','Wed','Thu','Fri','Sat']){
    const label=document.createElement('small');
    label.textContent=name;
    grid.append(label);
  }
  const year=calendarMonth.getFullYear(),month=calendarMonth.getMonth();
  for(let i=0;i<calendarMonth.getDay();i++)grid.append(document.createElement('span'));
  const days=new Date(year,month+1,0).getDate();
  for(let n=1;n<=days;n++){
    const date=new Date(year,month,n),total=totals.get(day(date))||0;
    const button=document.createElement('button');
    const ring=document.createElement('span'),number=document.createElement('span');
    ring.className='ring';
    ring.style.setProperty('--progress',(state.goal?Math.min(100,100*total/state.goal):0)+'%');
    number.textContent=n;
    ring.append(number);
    button.append(ring);
    button.setAttribute('aria-pressed',day(date)===day(selectedDate));
    button.setAttribute('aria-label',date.toLocaleDateString()+' · '+fmt(total)+' fl oz');
    button.onclick=()=>{selectedDate=date;renderCalendar()};
    grid.append(button);
  }
  const total=totals.get(day(selectedDate))||0;
  const goal=state.goal?' of '+fmt(state.goal)+' fl oz':'';
  el('calendar-detail').textContent=selectedDate.toLocaleDateString(undefined,{month:'short',day:'numeric'})+' · '+fmt(total)+' fl oz'+goal;
}
const pages=['today','calendar','settings'];
function showPage(selected){
  for(const page of pages){
    const active=page===selected;
    el(page+'-screen').hidden=!active;
    if(active)el(page+'-tab').setAttribute('aria-current','page');
    else el(page+'-tab').removeAttribute('aria-current');
  }
  if(selected==='calendar'){updateGoalPicker(false);renderCalendar()}
  window.scrollTo(0,0);
}
function changeMonth(step){
  calendarMonth=new Date(calendarMonth.getFullYear(),calendarMonth.getMonth()+step,1);
  selectedDate=calendarMonth;
  renderCalendar();
}
for(const page of pages)el(page+'-tab').onclick=()=>showPage(page);
el('health-sync').checked=Boolean(state.healthSyncPreview);
el('health-sync').onchange=event=>{
  state.healthSyncPreview=event.target.checked;
  persist();
};
el('prev-month').onclick=()=>changeMonth(-1);
el('next-month').onclick=()=>changeMonth(1);
function updateGoalPicker(open){
  el('goal-size').textContent=state.goal?fmt(state.goal)+' fl oz':'Set daily goal';
  el('goal-size').setAttribute('aria-expanded',String(open));
  el('goal-options').hidden=!open;
  el('goal-form').hidden=true;
}
function saveGoal(goal){
  state.goal=goal;
  persist();
  updateGoalPicker(false);
  renderCalendar();
  el('goal-size').focus();
}
el('goal-size').onclick=()=>updateGoalPicker(el('goal-options').hidden);
for(const preset of el('goal-options').querySelectorAll('[data-goal]')){
  preset.onclick=()=>saveGoal(Number(preset.dataset.goal));
}
el('goal-other').onclick=()=>{
  el('goal-form').hidden=false;
  el('goal').value=state.goal||'';
  el('goal').focus();
};
el('goal-form').onsubmit=event=>{
  event.preventDefault();
  const goal=el('goal').valueAsNumber;
  if(Number.isInteger(goal)&&goal>=1)saveGoal(goal);
};
render();
setInterval(render,60000);
window.addEventListener('pageshow',render);

// Fit the editor into the visible area while the software keyboard is open.
const visualViewport=window.visualViewport;
function fitReadingEditor(){
  if(!visualViewport||!editReadingDialog.open)return;
  const keyboardOpen=visualViewport.height<window.innerHeight-80;
  editReadingDialog.classList.toggle('keyboard-open',keyboardOpen);
  editReadingDialog.style.setProperty('--editor-top',keyboardOpen?(visualViewport.offsetTop+12)+'px':'0px');
  editReadingDialog.style.setProperty('--editor-height',Math.max(100,visualViewport.height-24)+'px');
}
visualViewport?.addEventListener('resize',fitReadingEditor);
editReadingDialog.addEventListener('close',()=>{
  editReadingDialog.classList.remove('keyboard-open');
  editReadingDialog.style.removeProperty('--editor-top');
  editReadingDialog.style.removeProperty('--editor-height');
});

const reminderDefaults={enabled:false,start:'09:00',hours:2,stop:true};
const initialReminders=state.reminders||reminderDefaults;
el('reminders-on').checked=initialReminders.enabled;
el('reminder-start').value=initialReminders.start;
el('reminder-hours').value=initialReminders.hours;
el('reminder-stop').checked=initialReminders.stop;
const notificationWorker='serviceWorker' in navigator
  ? navigator.serviceWorker.register('reminder-worker.js').then(()=>navigator.serviceWorker.ready).catch(()=>null)
  : Promise.resolve(null);
el('reminder-form').onsubmit=async event=>{
  event.preventDefault();
  const prefs={enabled:el('reminders-on').checked,start:el('reminder-start').value,hours:el('reminder-hours').valueAsNumber,stop:el('reminder-stop').checked};
  let status='Reminders saved.';
  if(prefs.enabled){
    try{
      if(typeof Notification==='undefined'||await Notification.requestPermission()!=='granted'||!await notificationWorker)throw Error();
    }catch{
      prefs.enabled=false;
      el('reminders-on').checked=false;
      status='Reminders are off. Open Waterline from the Home Screen and allow notifications in Settings.';
    }
  }
  state.reminders=prefs;
  persist();
  el('reminder-status').textContent=status;
};
async function checkReminder(){
  const prefs=state.reminders;
  if(!prefs?.enabled)return;
  const now=new Date();
  const [h,m]=prefs.start.split(':').map(Number);
  const elapsed=now.getHours()*60+now.getMinutes()-h*60-m;
  if(elapsed<0||elapsed%(60*prefs.hours)!==0)return;
  const key=day(now)+'/'+elapsed;
  if(state.lastReminder===key)return;
  const total=state.logs.filter(r=>day(r.time)===day(now)).reduce((sum,r)=>sum+fmt(r.oz),0);
  if(prefs.stop&&state.goal&&total>=state.goal)return;
  const registration=await notificationWorker;
  if(!registration||typeof Notification==='undefined'||Notification.permission!=='granted'||state.lastReminder===key)return;
  try{
    await registration.showNotification('Waterline',{body:'Time for a drink of water.',tag:key});
    state.lastReminder=key;
    persist();
  }catch{el('reminder-status').textContent='Phone notifications are unavailable.'}
}
setInterval(checkReminder,15000);
window.addEventListener('pageshow',checkReminder);
