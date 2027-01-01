// This panel never puts the referee credential in a URL or in browser storage.
const apiRoot=new URL('/api/',location.href).href
async function copyLink(button,url){
  try{
    await navigator.clipboard.writeText(url)
    const title=button.textContent
    button.textContent='已复制'
    button.disabled=true
    setTimeout(()=>{button.textContent=title;button.disabled=false},1800)
  }catch{
    window.prompt('长按复制链接',url)
  }
}
$('#shareGame').onclick=async e=>{
  const button=e.currentTarget
  const url=location.origin+location.pathname+location.hash.split('?')[0]
  if(navigator.share){
    try{
      await navigator.share({title:'剑高篮球联赛',url})
      return
    }catch(err){if(err.name==='AbortError')return}
  }
  await copyLink(button,url)
}
function openPhone(){
  show('连接裁判手机',`<div class="pair">
    <p>打开「班赛记分」，进入联赛。旧版 App 可从右上角菜单进入「建高篮球联赛」。</p>
    <label for="endpoint">联赛接口地址</label>
    <div class="endpoint"><input id="endpoint" readonly><button id="copyApi">复制地址</button></div>
    <p>在 App 中填入裁判令牌，点击「连接并同步」。选择场次，核对两队号码后再导入。</p>
    <div id="probe" role="status">正在检查网站…</div>
    <button id="probeAgain">重新检测</button>
    <div id="registration"></div>
  </div>`)
  const input=$('#endpoint')
  input.value=apiRoot
  input.onclick=()=>input.select()
  $('#copyApi').onclick=e=>copyLink(e.currentTarget,apiRoot)
  const status=$('#probe'), retry=$('#probeAgain')
  async function check(){
    retry.disabled=true
    status.textContent='正在检查网站…'
    try{
      const r=await fetch(syncConfig.feed,{cache:'no-store',signal:AbortSignal.timeout(6000)})
      const data=await r.json()
      if(!r.ok||data.schema!=='league-score/1')throw Error()
      status.textContent=data.demo?'测试环境，请勿记录正式比赛。':
        data.referee==='disabled'?'看板正常，裁判写入尚未开通。':
        data.referee==='setup'?'看板正常，需先登记参赛号码。':
        '比分接口正常。裁判权限以 App 连接结果为准。'
      if(data.referee==='setup')offerSetup()
    }catch{status.textContent='暂时连不上看板，请检查手机是否能访问互联网。'}
    finally{retry.disabled=false}
  }
  retry.onclick=check
  check()
}
document.addEventListener('click',e=>{
  if(e.target.closest('[data-phone]'))openPhone()
})
dialog.addEventListener('close',()=>{if($('.pair'))$('article').replaceChildren()})
if(syncConfig?.feed){
  $('footer').insertAdjacentHTML('afterbegin','<button class="phone-open" data-phone>连接裁判手机</button>')
}

// The form submits only jersey numbers. The Worker enforces roster sizes and uniqueness.
function offerSetup(){
  const panel=$('#registration')
  if(!panel||panel.firstChild)return
  panel.innerHTML='<button class="phone-open">登记四队号码</button>'
  panel.firstChild.onclick=()=>{
    panel.innerHTML=`<form id="numbers" autocomplete="off">
      <h4>首次登记</h4><p>每队一行，按球衣号码填写，用空格或逗号分隔。不要输入姓名。提交后号码会锁定。</p>
      ${Object.entries(teamSizes).map(([team,count])=>`<label>${team} 联队 · ${count} 人
      <input data-club="${team}" maxlength="80" required placeholder="依次输入 ${count} 个号码"></label>`).join('')}
      <label>裁判令牌<input id="secret" type="password" required autocomplete="off" autocapitalize="none" spellcheck="false"></label>
      <label class="verified"><input type="checkbox" required>已核对四队号码，确认锁定</label>
      <p role="alert"></p><button class="phone-open" type="submit">保存并开放赛程</button></form>`
    const form=$('#numbers')
    form.scrollIntoView({block:'nearest'})
    form.onsubmit=async e=>{
      e.preventDefault()
      const out=form.querySelector('[role="alert"]')
      const button=form.querySelector('button')
      const numbers={}
      for(const input of form.querySelectorAll('[data-club]')){
        const id=input.dataset.club
        const values=input.value.trim().split(/[、,，\s]+/)
        const unique=new Set(values.map(v=>v==='00'?v:String(Number(v))))
        if(values.length!==teamSizes[id]||values.some(v=>!/^\d{1,2}$/.test(v))||unique.size!==values.length){
          out.textContent=id+' 队需要 '+teamSizes[id]+' 个不重复的一到两位号码'
          input.focus()
          return
        }
        numbers[id]=values
      }
      const key=$('#secret').value.trim()
      $('#secret').value=''
      button.disabled=true
      out.textContent='正在提交…'
      try{
        const r=await fetch('/api/v1/registration',{method:'PUT',redirect:'error',
          headers:{'Content-Type':'application/json',Authorization:'Bearer '+key},
          body:JSON.stringify(numbers),signal:AbortSignal.timeout(10000)})
        const reply=await r.json()
        if(!r.ok||!reply.registered){
          out.textContent=reply.error||'未保存，请重试'
          return
        }
        panel.replaceChildren()
        $('#probe').textContent='号码已登记。请在裁判 App 中重新连接或刷新赛程。'
        $('#probe').scrollIntoView({block:'nearest'})
      }catch{out.textContent='没有收到回执，请重新检测网站状态。'}
      finally{button.disabled=false}
    }
  }
}
