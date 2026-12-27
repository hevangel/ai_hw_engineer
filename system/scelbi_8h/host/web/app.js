const $=id=>document.getElementById(id);
let current=null, trap=false, busy=false, ttyShown='';
const hex=(n,w=2)=>Number(n).toString(16).toUpperCase().padStart(w,'0');

// 8H Users Manual sample programs as [address, byte] POKE lists, generated
// by scripts/prepare_8h_image.py (diag page 01 / flash), including the
// documented reset-trampoline relocations. Presentation only: the bytes
// go through the same /api/control POKE the front panel uses.
const DIAG_POKE=[[0,68], [1,64], [2,0], [3,160], [4,72], [5,13], [6,0], [7,62], [8,255], [9,199], [10,4], [11,1], [12,43], [13,255], [14,168], [15,30], [16,128], [17,70], [18,71], [19,0], [20,48], [21,72], [22,17], [23,0], [24,25], [25,72], [26,17], [27,0], [28,0], [29,68], [30,14], [31,0], [32,0], [33,0], [34,0], [35,0], [36,0], [37,0], [38,0], [39,0], [40,0], [41,0], [42,0], [43,0], [44,0], [45,0], [46,0], [47,0], [48,0], [49,0], [50,0], [51,0], [52,0], [53,0], [54,0], [55,0], [56,0], [57,0], [58,0], [59,0], [60,0], [61,0], [62,0], [63,0], [64,46], [65,1], [66,54], [67,0], [68,68], [69,14], [70,0], [71,168], [72,248], [73,199], [74,160], [75,72], [76,13], [77,0], [78,62], [79,255], [80,199], [81,4], [82,1], [83,43], [84,255], [85,0], [86,0]];
const FLASH_POKE=[[0,68], [1,21], [2,0], [3,192], [4,72], [5,9], [6,0], [7,46], [8,0], [9,199], [10,32], [11,72], [12,9], [13,0], [14,24], [15,195], [16,4], [17,232], [18,72], [19,9], [20,0], [21,30], [22,0], [23,68], [24,64], [25,0], [26,0], [27,0], [28,0], [29,0], [30,0], [31,0], [32,0], [33,0], [34,0], [35,0], [36,0], [37,0], [38,0], [39,0], [40,0], [41,0], [42,0], [43,0], [44,0], [45,0], [46,0], [47,0], [48,0], [49,0], [50,0], [51,0], [52,0], [53,0], [54,0], [55,0], [56,0], [57,0], [58,0], [59,0], [60,0], [61,0], [62,0], [63,0], [64,40], [65,197], [66,4], [67,192], [68,72], [69,9], [70,0], [71,68], [72,7], [73,0]];

async function loadProgram(pairs){
  await send('PAUSE');
  for(const [address,value] of pairs) await send('POKE',{address,value});
  await send('RESET');
  await send('AUTO');
}

function bits(container,count,interactive,onChange){
  for(let bit=count-1;bit>=0;bit--){
    const cell=document.createElement('div');cell.className='bit';
    const item=document.createElement(interactive?'button':'span');
    item.className=interactive?'switch':'led';item.dataset.bit=bit;
    if(interactive){item.type='button';item.setAttribute('aria-label',`Bit ${bit}`);item.onclick=()=>onChange(bit)}
    cell.append(item,document.createTextNode(String(bit)));container.append(cell);
  }
}
bits($('addressLamps'),14,false);
bits($('dataLamps'),8,false);

function render(s){
  current=s;
  $('pc').textContent=hex(s.pc,4);$('a').textContent=hex(s.a);
  $('flags').textContent=s.flags.toString(2).padStart(4,'0');
  $('instructions').textContent=s.instructions.toLocaleString();
  $('cycleCount').textContent=s.cycles.toLocaleString();
  $('pending').textContent=s.pendingInput;
  $('memBytes').textContent=s.memoryBytes?s.memoryBytes/1024+' KiB':'-';
  $('addressValue').textContent=hex(s.address,4);$('dataValue').textContent=hex(s.data);
  $('statusText').textContent=s.halted?'STOPPED':s.running?'RUN':'WAIT';
  $('statusLamp').className='status-lamp '+(s.running?'on':'wait');
  for(const [id,value] of [['addressLamps',s.address],['dataLamps',s.data]])
    for(const el of $(id).querySelectorAll('.led'))el.classList.toggle('on',!!(value&(1<<Number(el.parentElement.textContent))));
  for(const el of $('cycles').children)el.classList.toggle('active',!!s[el.dataset.key]);
  $('memory').replaceChildren(...s.memory.map(v=>{const e=document.createElement('span');e.textContent=hex(v);return e}));
  $('auto').classList.toggle('selected',s.running);
  $('trap').textContent=s.trapEnabled?'TRAP ON':'TRAP OFF';$('trap').classList.toggle('selected',s.trapEnabled);
  renderTty(s.tty||'');
}
function renderTty(t){
  if(t===ttyShown)return;
  const grown=t.length>ttyShown.length&&t.startsWith(ttyShown);
  const from=ttyShown.length;
  ttyShown=t;
  if(grown){
    // Fast path: only the new bytes (from the previous log length).
    let text='';
    for(let i=from;i<t.length;i+=2){
      text+=String.fromCharCode(parseInt(t.substr(i,2),16)&0x7f);
    }
    appendTty(text.replace(/[^\x20-\x7e\n]/g,'·'));
  }else{
    const text=[...t.matchAll(/../g)].map(p=>String.fromCharCode(parseInt(p[0],16)&0x7f)).join('');
    $('ttyOut').textContent=text.replace(/[^\x20-\x7e\n]/g,'·');
    $('ttyOut').scrollTop=$('ttyOut').scrollHeight;
  }
}
function appendTty(text){
  if(!text)return;
  const el=$('ttyOut');
  el.textContent+=text;
  while(el.textContent.length>8000)el.textContent=el.textContent.slice(1000);
  el.scrollTop=el.scrollHeight;
}
async function send(action,extra={}){
  if(busy)return;busy=true;
  try{const response=await fetch('/api/control',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({action,...extra})});const s=await response.json();if(!response.ok)throw Error(s.error||response.status);render(s);$('error').textContent=''}
  catch(err){$('error').textContent=String(err)}finally{busy=false}
}
async function poll(){
  if(busy)return;
  try{const response=await fetch('/api/state');const s=await response.json();if(!response.ok)throw Error(s.error||response.status);render(s);$('error').textContent=''}
  catch(err){$('error').textContent=String(err)}
}
async function ttySendText(text){
  if(!text)return;
  try{const response=await fetch('/api/tty',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({text})});const s=await response.json();if(!response.ok)throw Error(s.error||response.status);render(s);$('error').textContent=''}
  catch(err){$('error').textContent=String(err)}
}
$('ttySend').onclick=()=>{const v=$('ttyIn').value;$('ttyIn').value='';ttySendText(v+'\r')};
$('ttyIn').addEventListener('keydown',e=>{if(e.key==='Enter'){const v=$('ttyIn').value;$('ttyIn').value='';ttySendText(v+'\r')}});
for(const b of document.querySelectorAll('.digit'))
  b.onclick=()=>ttySendText(b.dataset.d==='-'?'-':b.dataset.d);
$('loadDiag').onclick=()=>loadProgram(DIAG_POKE);
$('loadFlash').onclick=()=>loadProgram(FLASH_POKE);
$('auto').onclick=()=>send('AUTO');$('pause').onclick=()=>send('PAUSE');$('init').onclick=()=>send('RESET');
$('step').onclick=()=>send(document.querySelector('input[name=stepMode]:checked').value==='cycle'?'CYCLE':'STEP');
$('trap').onclick=()=>{const addr=parseInt($('trapAddress').value,16);if(!Number.isInteger(addr)||addr<0||addr>0x3fff){$('error').textContent='Trap address must be 0000–3FFF';return}trap=!trap;send('TRAP',{enabled:trap,address:addr})};
poll();setInterval(poll,180);
