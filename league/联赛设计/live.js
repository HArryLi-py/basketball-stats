const syncConfig=/*HFLS_CONFIG*/null
let offline=false, lastFeed='', lastContact=0, receivedFeed=false
function phase(g){
  if(!g.snapshot) return g.status
  if(g.review) return '待复核'
  return {running:'比赛中',stopped:'停表',break:'休息',final:'已结束'}[g.snapshot.status]
}
function quarter(n,regular){
  return n<=regular?'第 '+n+' 节':'加时 '+(n-regular)
}
function duration(ms,roundUp=true){
  const sec=Math.max(0,Math[roundUp?'ceil':'floor'](ms/1000))
  return [Math.floor(sec/60),sec%60].map(n=>String(n).padStart(2,'0')).join(':')
}
function displayClock(g){
  const s=g.snapshot
  const elapsed=Math.max(0,(offline?lastContact:Date.now())-s.updatedMs)
  const rest=s.status==='break'
  const running=s.status==='running'
  const remaining=rest?s.restMs-elapsed:s.remainingMs-(running?elapsed:0)
  const shot=s.shotMs===null?'':' · 进攻 '+duration(s.shotMs-(running?elapsed:0))
  return quarter(s.period,s.regulationPeriods)+'　'+(rest?'休息 ':'')+duration(remaining)+(rest?'':shot)+(offline?' · 已断连':'')
}
function clockLine(g){
  return !g.snapshot||g.snapshot.status==='final'?'':`<span class="floor-clock" data-clock="${g.i}">${displayClock(g)}</span>`
}
function shooting(p) {
  return p.made+'/'+p.attempted
}
function boxTable(side){
  const lines=[...(side.players||[])].sort((a,b)=>b.points-a.points || b.rebounds-a.rebounds || b.assists-a.assists).map(p=>['#'+p.number,p])
  if(side.unassignedCount) lines.push(['待分配',side.unassigned])
  lines.push(['合计',side.totals])
  return section(side.id+' 联队 · 统计',`<div class="scroller"><table class="boxscore">
    <thead><tr>${['号码','得分','篮板','助攻','抢断','盖帽','犯规','失误','两分','三分','罚球','前板','后板','上场'].map(h=>'<th>'+h+'</th>').join('')}</tr></thead>
    <tbody>${lines.map(([label,p])=>'<tr>'+[label,p.points,p.rebounds,p.assists,p.steals,p.blocks,p.fouls,p.turnovers,
      shooting(p.two),shooting(p.three),shooting(p.freeThrow),p.offensiveRebounds,p.defensiveRebounds,
      p.playedMs==null?'—':duration(p.playedMs,false)].map(v=>'<td>'+v+'</td>').join('')+'</tr>').join('')}</tbody>
    </table></div>`, '<small>命中 / 出手</small>')
}
function scorePanel(g){
  const s=g.snapshot
  if(!s) return ''
  const period=Array.from({length:s.period},(_,i)=>quarter(i+1,s.regulationPeriods))
  const update=new Date(s.updatedMs).toLocaleString('zh-CN',{timeZone:'Asia/Shanghai',hour12:false})
  const detailed=s.teams.every(t=>t.timeoutsByPeriod&&t.foulsByPeriod)
  const timeout=t=>{
    if(!detailed||s.status==='final')return '已用暂停 '+t.timeouts
    const start=s.period<=2?0:s.period<=4?2:s.period-1
    return (s.period<=4?'本半场':'本次加时')+'暂停剩余 '+(1-t.timeoutsByPeriod.slice(start).reduce((a,b)=>a+b,0))
  }
  const rows=(label,key)=>s.teams.map(t=>{
    const values=t[key]
    return '<tr><td>'+t.id+' '+label+'</td>'+[...values,values.reduce((a,b)=>a+b,0)].map(n=>'<td>'+n+'</td>').join('')+'</tr>'
  }).join('')
  const metadata=s.teams.map((t,i)=>`<span><b>${t.id} 联队${s.possession===i?' · 球权':''}</b>本节犯规 ${t.periodFouls}　${timeout(t)}</span>`).join('')
  const badge=t=>`<a class="side-link" href="#/teams/${t}"><b class="badge ${t}"></b>${t} 联队</a>`
  const board=`<section class="liveboard">
    <div class="matchup">
      <div class="score-top"><strong>${g.stage} · ${gameNumber(g)}</strong><span>${phase(g)}</span></div>
      <div class="tally">${badge(g.a)}<div><i>${result(g)}</i>${clockLine(g)}</div>${badge(g.b)}</div>
      <small>${dateText(g)}　${g.time}　·　学校室内篮球场</small>
    </div>
    <div class="floor-info">${metadata}</div>
    <div class="scroller"><table class="${s.period>4?'extended':''}"><thead><tr><th>球队</th>${period.map((label,i)=>'<th aria-label="'+label+'">'+(s.period>4?(i<s.regulationPeriods?(i+1)+'节':'加'+(i+1-s.regulationPeriods)):label)+'</th>').join('')}<th>合计</th></tr></thead>
    <tbody>${rows('联队','byPeriod')}${detailed?rows('队犯','foulsByPeriod')+rows('暂停','timeoutsByPeriod'):''}</tbody></table></div>
    <div class="score-foot"><small>更新于 ${update}</small>${link('schedule','全部赛程 →')}</div>
    ${g.review?'<p>终场平分，暂缓计入积分榜和晋级图。</p>':''}</section>`
  return board+(s.status==='final'?s.teams.map(boxTable).join(''):'')
}

function tickClocks(){
  document.querySelectorAll('[data-clock]').forEach(el=>{
    const stamp=displayClock(games[Number(el.dataset.clock)])
    if(el.textContent!==stamp)el.textContent=stamp
  })
}
function connectionNote(demo){
  const el=$('#linkState')
  el.hidden=!demo&&!offline
  el.textContent=[demo?'演示数据 · 非正式赛果':'',offline?'比分连接中断，显示上次同步数据':''].filter(Boolean).join('　/　')
  document.body.classList.toggle('example-data',demo)
  document.body.classList.toggle('no-feed',offline)
  if(syncConfig?.feed){
    const stamp=new Date(lastContact).toLocaleTimeString('zh-CN',{hour12:false})
    for(const b of document.querySelectorAll('.feed-check')){
      b.hidden=false
      b.textContent=offline?'断线 · 重试':receivedFeed?'刷新于 '+stamp:'正在连接…'
      b.title='点击刷新网站比分'
      b.setAttribute('aria-label',b.textContent+'，点击刷新比分')
    }
  }
  tickClocks()
}
function updateScores(data){
  if(data.schema!=='league-score/1') throw Error('协议不兼容')
  const key=JSON.stringify(data)
  if(key!==lastFeed){
    const state=seasonState(data.scores,data.bronze)
    const openTree=$('#tree details')?.open
    const x=[...document.querySelectorAll('.scroller')].map(el=>el.scrollLeft)
    const focused=document.activeElement?.name
    games=state.games
    official=state.official
    stateData.bronze=data.bronze
    refreshLeague()
    render(false)
    if(openTree && $('#tree details')) $('#tree details').open=true
    document.querySelectorAll('.scroller').forEach((el,i)=>el.scrollLeft=x[i]||0)
    if(focused) $('#filters')?.elements.namedItem(focused)?.focus({preventScroll:true})
    lastFeed=key
  }
  lastContact=Date.now()
  offline=false
  connectionNote(data.demo)
}
function startScores(){
  if(!syncConfig) return
  updateScores(syncConfig.initial)
  if(syncConfig.replay){
    const bar=document.createElement('div')
    bar.className='demo-controls'
    bar.innerHTML='<span>模拟裁判操作</span>'
    const steps=['开表','停表','完赛']
    let selected=0
    for(const [i,state] of syncConfig.replay.entries()){
      const b=document.createElement('button')
      b.textContent=steps[i]
      b.onclick=()=>{
        const snapshot=state.scores.G01
        snapshot.updatedMs=Date.now()
        updateScores(state)
        selected=i
        bar.querySelectorAll('button').forEach((btn,k)=>btn.setAttribute('aria-pressed',String(k===selected)))
      }
      b.setAttribute('aria-pressed',String(i===0))
      bar.append(b)
    }
    $('#linkState').after(bar)
    if(!location.hash)location.hash='/games/G01'
    bar.querySelector('button').click()
    setInterval(tickClocks,250)
    return
  }
  if(!syncConfig.feed)return
  let nextPoll, fetching=false
  const checks=document.querySelectorAll('.feed-check')
  async function poll(){
    clearTimeout(nextPoll)
    if(document.hidden||fetching)return
    fetching=true
    checks.forEach(b=>b.setAttribute('aria-busy','true'))
    let delay=5000
    const controller=new AbortController()
    const timer=setTimeout(()=>controller.abort(),5000)
    try{
      const response=await fetch(syncConfig.feed,{cache:'no-store',signal:controller.signal})
      if(!response.ok)throw Error('同步失败')
      const data=await response.json()
      receivedFeed=true
      updateScores(data)
      const active=Object.values(data.scores).some(game=>game.status!=='final')
      const watching=document.body.dataset.route==='games'
      delay=active?2000:Math.min(syncConfig.idleMs||2000,watching?5000:30000)
    }catch{
      offline=true
      connectionNote(syncConfig.initial.demo)
    }finally{
      clearTimeout(timer)
      checks.forEach(b=>b.removeAttribute('aria-busy'))
      fetching=false
      if(!document.hidden)nextPoll=setTimeout(poll,delay)
    }
  }
  setInterval(tickClocks,250)
  document.addEventListener('visibilitychange',poll)
  window.addEventListener('online',poll)
  window.addEventListener('hashchange',poll)
  window.addEventListener('offline',()=>{
    offline=true
    connectionNote(syncConfig.initial.demo)
  })
  checks.forEach(b=>b.onclick=poll)
  poll()
}
