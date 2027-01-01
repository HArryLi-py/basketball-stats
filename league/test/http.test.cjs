'use strict'
const {test}=require('node:test')
const assert=require('node:assert/strict')
const {mkdtempSync,rmSync}=require('node:fs')
const {join}=require('node:path')
const {tmpdir}=require('node:os')
const {createLeague}=require('../server.cjs')
const {readRosters,exampleRosters}=require('../protocol.cjs')
const {seasonState}=require('../season.cjs')
const [running,stopped,final]=require('./snapshots.json')
const token='test-only-not-for-live-matches'
async function start(t,options={}) {
  const rosters=exampleRosters()
  rosters.A[6].name='私有测试姓名'
  const {server,state}=createLeague({file:':memory:',rosters,token,...options})
  await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve))
  const url='http://127.0.0.1:'+server.address().port
  const close=()=>new Promise(resolve=>server.close(resolve))
  t.after(()=>server.listening?close():undefined)
  const headers={Authorization:'Bearer '+token,'Content-Type':'application/json'}
  const schedule=async()=> (await fetch(url+'/api/v1/fixtures',{headers})).json()
  const send=async(data,code=200,id=data.fixtureId)=>{
    const r=await fetch(url+'/api/v1/fixtures/'+id+'/score',{method:'PUT',headers,body:JSON.stringify(data)})
    const reply=await r.json()
    assert.equal(r.status,code,JSON.stringify(reply))
    if (code===200) assert.deepEqual(reply,{fixtureId:id,gameId:data.gameId,revision:data.revision})
  }
  return {send,url,schedule,state,close}
}
test('裁判权限、队员隔离和公开页',async t=>{
  const {send,url,schedule}=await start(t)
  assert.equal((await fetch(url+'/api/v1/fixtures')).status,401)
  assert.equal((await fetch(url+'/api/v1/fixtures/G01/score',{method:'PUT'})).status,401)
  assert.equal((await fetch(url+'/private/players.json')).status,404)
  const {fixtures,schema}=await schedule()
  assert.equal(schema,'league-score/1')
  assert.deepEqual(fixtures.map(f=>f.teams.map(t=>t.id).join('')),['AD','AB','CD','BC','AC','BD'])
  assert.equal(fixtures[1].startsAt,'2027-01-10T16:20:00+08:00')
  assert.equal(fixtures[0].teams[0].players[6].name,'私有测试姓名')
  await send({...final,candidates:['不应公开'],clipName:'not-public.mov'})
  for(const path of ['/','/api/v1/public']){
    const text=await (await fetch(url+path)).text()
    for(const v of [token,'私有测试姓名','不应公开','not-public.mov','example-G01','"players":','"A-7"'])
      assert.equal(text.includes(v),false,v)
  }
})
test('停表、更正、断线重放、SQLite 重启和终场锁定',async t=>{
  const dir=mkdtempSync(join(tmpdir(),'hfls-'))
  const file=join(dir,'test.sqlite')
  const live=await start(t,{file,showPlayers:true})
  await live.send(running)
  await live.send({...running,gameId:'foreign',revision:6},409)
  await live.send(stopped)
  await live.send(running,409)
  const correction=structuredClone(stopped)
  correction.teams[1].byPeriod[0]=correction.teams[1].score=2
  await live.send(correction,409)
  await live.send({...correction,revision:9})
  assert.equal(live.state().scores.G01.teams[1].score,2)
  const finish={...final,revision:10}
  await live.send(finish)
  await live.close()
  const restored=await start(t,{file,showPlayers:true})
  await restored.send(finish)
  await restored.send({...finish,revision:11},409)
  assert.equal((await restored.schedule()).fixtures.some(f=>f.id==='G01'),false)
  const sides=restored.state().scores.G01.teams
  assert.deepEqual(sides.map(t=>t.players.find(p=>p.number==='7').points),[3,4])
  assert.ok(!JSON.stringify(sides).includes('私有测试姓名'))
  await restored.close()
  rmSync(dir,{recursive:true})
})
test('非法汇总、未知名单、提前提交季后赛',async t=>{
  const {send,state}=await start(t)
  for(const mutate of [
    s=>s.byPeriod[0]++,s=>s.players[0].id='wrong',
    s=>s.players[0].rebounds++,s=>s.totals.three.attempted=0
  ]){
    const input=structuredClone(final)
    mutate(input.teams[0])
    await send(input,422)
  }
  await send({...final,fixtureId:'G07'},409)
  await send({...final,teams:final.teams.toReversed()},409)
  assert.deepEqual(state().scores,{})
})
test('双方重号和 0 / 00 有效，同队 7 / 07 不可重复',()=>{
  const r=exampleRosters()
  r.A[0].number='00'
  r.A[1].number='0'
  assert.equal(readRosters(r).A.players[0].number,'00')
  r.A[2].number='07'
  assert.throws(()=>readRosters(r))
})
function makeFinal(f,draw=false){
  const m=structuredClone(final)
  m.fixtureId=f.id
  m.gameId='example-'+f.id
  m.teams=f.teams.map(({id,players},i)=>{
    const s=structuredClone(final.teams[draw?0:1-i])
    s.id=id
    s.players=players.map((p,j)=>({...s.players[j===6?6:0],id:p.id}))
    return s
  })
  return m
}
test('平分存档不计入积分、不提前晋级',async t=>{
  const {send,state,schedule}=await start(t)
  await send(makeFinal((await schedule()).fixtures[0],true))
  const {games,official}=seasonState(state().scores)
  assert.ok(games[0].review)
  assert.equal(official.rows[0].gp,0)
  assert.equal(official.ready,false)
})
test('六场循环赛、资格赛、总决赛、季军赛使用同一晋级逻辑',async t=>{
  const {send,schedule,state}=await start(t,{bronze:'on'})
  for(const f of (await schedule()).fixtures) await send(makeFinal(f))
  const q=(await schedule()).fixtures
  assert.equal(q.length,1)
  assert.equal(q[0].id,'G07')
  const {official}=seasonState(state().scores,'on')
  assert.ok(official.ready)
  assert.deepEqual(q[0].teams.map(t=>t.id),[official.q.a,official.q.b])
  await send(makeFinal(q[0]))
  const rest=(await schedule()).fixtures
  assert.deepEqual(rest.map(f=>f.id),['G08','G09'])
  assert.equal(rest[0].teams[0].id,'A')
  for(const f of rest) await send(makeFinal(f))
  assert.equal((await schedule()).fixtures.length,0)
  const results=seasonState(state().scores,'on').official
  assert.equal(results.final.winner,'A')
  assert.ok(results.place3)
})

test('联赛逐节核对、加时、终场与匿名公开', async t=>{
  const {send,state}=await start(t)
  const s=structuredClone(final)
  Object.assign(s,{period:6,remainingMs:0,shotMs:null,regulationPeriods:4})
  for(const a of s.teams)Object.assign(a,{
    byPeriod:[0,0,0,0,0,a.score],foulsByPeriod:[0,0,0,0,0,a.periodFouls],
    timeouts:4,timeoutsByPeriod:[0,1,1,0,1,1]})
  for(const patch of [
    {timeoutsByPeriod:[1,1,0,0,1,1]},
    {foulsByPeriod:[1,0,0,0,0,0]},
    {timeoutsByPeriod:[]},
  ]){
    const bad=structuredClone(s)
    Object.assign(bad.teams[0],patch)
    await send(bad,422)
  }
  await send({...s,remainingMs:500},422)
  await send(s)
  await send(s)
  const side=state().scores.G01.teams[0]
  assert.deepEqual(side.timeoutsByPeriod,[0,1,1,0,1,1])
  assert.ok(!side.players)
})
