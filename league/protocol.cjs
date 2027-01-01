'use strict'
const {seasonState,gameNumber} = require('./season.cjs')
const sizes = require('./联赛设计/team_sizes.json')
const schema = 'league-score/1'
const idPattern = /^[a-zA-Z0-9_-]{1,80}$/
const boxKeys = ['points','rebounds','assists','steals','blocks','fouls','turnovers','offensiveRebounds','defensiveRebounds']
const shots = ['two','three','freeThrow']

function check(valid, msg='统计格式错误', status=422) {
  if (!valid) throw Object.assign(new Error(msg),{status})
}
function integer(n,max=1000000) {
  check(Number.isSafeInteger(n) && n>=0 && n<=max)
  return n
}
function record(value) {
  check(value && typeof value==='object' && !Array.isArray(value))
  return value
}
function validId(id) {
  check(typeof id==='string' && idPattern.test(id),'ID 无效')
  return id
}

function exampleRosters() {
  return Object.fromEntries(Object.entries(sizes).map(([team,n])=>[team,
    Array.from({length:n},(_,i)=>({id:team+'-'+(i+1),number:String(i+1)}))
  ]))
}
function readRosters(source) {
  const ids=new Set(), teams={}
  for (const [id,n] of Object.entries(sizes)) {
    const players=record(source)[id], numbers=new Set()
    check(Array.isArray(players) && players.length===n, id+' 队应登记 '+n+' 人')
    teams[id]={id,name:id+' 联队',players:players.map(player=>{
      const {id:pid,number,name}=record(player)
      check(!ids.has(validId(pid)), '球员 ID 重复')
      ids.add(pid)
      check(typeof number==='string' && /^\d{1,2}$/.test(number),'号码应为一到两位数字字符串')
      const key=number==='00'?'00':String(Number(number))
      check(!numbers.has(key),id+' 队号码重复')
      numbers.add(key)
      if(name!==undefined) check(typeof name==='string' && name.trim() && name.length<=90 && !/[\x00-\x1f]/.test(name),'姓名无效')
      return {id:pid,number,...(name?{name:name.trim()}:{})}
    })}
  }
  return teams
}

// Keep the exact roster associated with the first accepted snapshot.
function fixtures(teams,rows,bronze,demo) {
  const scores=Object.fromEntries(rows.map(r=>[r.body.fixtureId,r.body]))
  const {games}=seasonState(scores,bronze)
  return games.filter(g=>teams[g.a] && teams[g.b] && (g.i!==8 || bronze==='on')).map(g=>{
    const id=gameNumber(g)
    const stored=rows.find(r=>r.body.fixtureId===id)
    return {id,title:(demo?'演示 · ':'')+'剑高篮球联赛 · '+g.stage+' '+id+' · '+g.status,
      startsAt:g.iso+'T'+g.time+':00+08:00',teams:stored?.teams ?? [teams[g.a],teams[g.b]]}
  })
}

function box(raw) {
  record(raw)
  const stats={}
  for(const key of boxKeys) stats[key]=integer(raw[key])
  for(const key of shots){
    const {made,attempted}=record(raw[key])
    stats[key]={made:integer(made),attempted:integer(attempted)}
    check(made<=attempted,'命中次数超过出手次数')
  }
  check(stats.points===2*stats.two.made+3*stats.three.made+stats.freeThrow.made,'投篮与总分不符')
  check(stats.rebounds>=stats.offensiveRebounds+stats.defensiveRebounds,'篮板统计不符')
  return stats
}

function side(raw,team,period,final) {
  const {id,score,byPeriod,periodFouls,timeouts}=record(raw)
  check(id===team.id,'主客队与赛程不符',409)
  check(Array.isArray(byPeriod) && byPeriod.length===period &&
    byPeriod.reduce((s,v)=>s+integer(v),0)===score,'分节与总分不符')
  const out={id,score:integer(score),byPeriod,periodFouls:integer(periodFouls),timeouts:integer(timeouts)}
  if(raw.foulsByPeriod!==undefined || raw.timeoutsByPeriod!==undefined){
    const {foulsByPeriod:f,timeoutsByPeriod:t}=raw
    check([f,t].every(a=>Array.isArray(a)&&a.length===period),'分节记录不完整')
    f.forEach(v=>integer(v))
    t.forEach(v=>integer(v,1))
    check(f.at(-1)===periodFouls && t.reduce((a,b)=>a+b,0)===timeouts,'队犯或暂停不符')
    check((t[0]+(t[1]??0))<=1&&((t[2]??0)+(t[3]??0))<=1,'每半场各一次暂停')
    out.foulsByPeriod=f
    out.timeoutsByPeriod=t
  }
  if (!final) return out
  const roster=new Set(team.players.map(p=>p.id))
  check(Array.isArray(raw.players) && raw.players.length===roster.size,'名单不完整')
  const players=raw.players.map(p=>{
    record(p)
    check(roster.delete(p.id),'球员 ID 与名单不符或重复')
    return {id:p.id,playedMs:p.playedMs===null?null:integer(p.playedMs,86400000),...box(p)}
  })
  const totals=box(raw.totals), unassigned=box(raw.unassigned)
  const parts=[...players,unassigned]
  if(out.foulsByPeriod)check(out.foulsByPeriod.reduce((a,b)=>a+b,0)===totals.fouls,'分节队犯与总计不符')
  check(totals.points===score && periodFouls<=totals.fouls,'球队汇总不符')
  for(const key of boxKeys)
    check(parts.reduce((s,p)=>s+p[key],0)===totals[key],key+' 汇总不符')
  for(const key of shots)
    for(const field of ['made','attempted'])
      check(parts.reduce((s,p)=>s+p[key][field],0)===totals[key][field],key+' 汇总不符')
  return {...out,totals,unassigned,unassignedCount:integer(raw.unassignedCount),players}
}

// Whitelist fields instead of storing arbitrary incoming JSON.
function validate(raw,fixture) {
  record(raw)
  const {fixtureId,gameId,revision,updatedMs,status,period,regulationPeriods,remainingMs,shotMs,restMs,possession}=raw
  check(raw.schema===schema && fixtureId===fixture.id,'场次或协议不符')
  validId(gameId)
  check(integer(revision,Number.MAX_SAFE_INTEGER)>0 && integer(updatedMs,Number.MAX_SAFE_INTEGER)>0)
  check(['running','stopped','break','final'].includes(status))
  check(integer(period,100)>0 && integer(regulationPeriods,12)>0)
  integer(remainingMs,3600000)
  if(shotMs!==null) integer(shotMs,60000)
  integer(restMs,3600000)
  check([0,1,null].includes(possession))
  check(Array.isArray(raw.teams) && raw.teams.length===2)
  const teams=raw.teams.map((t,i)=>side(t,fixture.teams[i],period,status==='final'))
  if(teams.some(t=>t.foulsByPeriod)){
    check(teams.every(t=>t.foulsByPeriod)&&regulationPeriods===4&&shotMs===null)
    if(status==='final')check(period>=4&&remainingMs===0&&teams[0].score!==teams[1].score,'请完成常规时间并决出胜负')
  }
  return {schema,fixtureId,gameId,revision,updatedMs,status,period,regulationPeriods,remainingMs,shotMs,restMs,possession,teams}
}

function publicState(rows,bronze,demo,showPlayers) {
  const scores={}
  for(const row of rows) {
    const {gameId,teams,...snapshot}=row.body
    scores[snapshot.fixtureId]={...snapshot,teams:teams.map(({players,...t},i)=>{
      if(showPlayers && players){
        const numbers=new Map(row.teams[i].players.map(p=>[p.id,p.number]))
        t.players=players.map(({id,...p})=>({number:numbers.get(id),...p}))
      }
      return t
    })}
  }
  return {schema,bronze,demo,scores}
}
module.exports={check,exampleRosters,readRosters,fixtures,validate,publicState,schema}
