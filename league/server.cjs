'use strict'
const {createServer}=require('node:http')
const {DatabaseSync}=require('node:sqlite')
const {timingSafeEqual}=require('node:crypto')
const {readFileSync,mkdirSync,writeFileSync}=require('node:fs')
const {join,resolve,dirname}=require('node:path')
const {check,exampleRosters,readRosters,fixtures,validate,publicState,schema}=require('./protocol.cjs')
const {seasonState}=require('./season.cjs')

const template=readFileSync(join(__dirname,'public/index.html'),'utf8')
function page(config) {
  return template.replace('/*HFLS_CONFIG*/null',()=>JSON.stringify(config).replaceAll('<','\\u003c'))
}

function createLeague({file,rosters,token,bronze='pending',demo=false,showPlayers=false}) {
  check(['on','off','pending'].includes(bronze),'季军赛配置无效')
  check(typeof token==='string' && /^[!-~]{24,1024}$/.test(token),'请配置至少 24 位裁判令牌')
  const expected=Buffer.from('Bearer '+token)
  const teams=readRosters(rosters)
  const db=new DatabaseSync(file)
  db.exec('PRAGMA busy_timeout=3000; CREATE TABLE IF NOT EXISTS snapshots (fixture TEXT PRIMARY KEY, body TEXT NOT NULL, teams TEXT NOT NULL)')
  const read=db.prepare('SELECT body,teams FROM snapshots ORDER BY fixture')
  const save=db.prepare('INSERT INTO snapshots(fixture,body,teams) VALUES(?,?,?) ON CONFLICT(fixture) DO UPDATE SET body=excluded.body')
  const rows=()=>read.all().map(r=>({body:JSON.parse(r.body),teams:JSON.parse(r.teams)}))
  const state=()=>publicState(rows(),bronze,demo,showPlayers)
  const list=data=>fixtures(teams,data,bronze,demo)
  const initial=rows()
  check(initial.every(r=>list(initial).some(f=>f.id===r.body.fixtureId)),'当前设置与已保存比赛不兼容')

  function accept(id,raw) {
    db.exec('BEGIN IMMEDIATE')
    try {
      const data=rows()
      const fixture=list(data).find(f=>f.id===id)
      check(fixture,'场次不存在或对阵未定',409)
      const body=validate(raw,fixture)
      const previous=data.find(r=>r.body.fixtureId===id)?.body
      const {fixtureId,gameId,revision}=body
      const encoded=JSON.stringify(body)
      if(!previous || JSON.stringify(previous)!==encoded) {
        check(!previous || (previous.gameId===gameId && previous.revision<revision && previous.status!=='final'),
          '其他比赛已绑定、旧版本或终场已锁定',409)
        save.run(id,encoded,JSON.stringify(fixture.teams))
        seasonState(state().scores,bronze)
      }
      db.exec('COMMIT')
      return {fixtureId,gameId,revision}
    } catch(error) {
      db.exec('ROLLBACK')
      throw error
    }
  }

  const server=createServer(async(req,res)=>{
    const send=(code,data,html=false)=>{
      res.writeHead(code,{'Cache-Control':'no-store','X-Content-Type-Options':'nosniff',
        'Content-Type':(html?'text/html':'application/json')+'; charset=utf-8'})
      res.end(html?data:JSON.stringify(data))
    }
    try {
      const path=req.url.split('?')[0]
      if(req.method==='GET' && ['/', '/index.html'].includes(path))
        return send(200,page({feed:'/api/v1/public',initial:state()}),true)
      if(req.method==='GET' && path==='/api/v1/public') return send(200,state())
      const match=path.match(/^\/api\/v1\/fixtures\/(G0[1-9])\/score$/)
      const schedule=req.method==='GET' && path==='/api/v1/fixtures'
      check(schedule || (req.method==='PUT' && match),'未找到请求路径',404)
      const auth=Buffer.from(req.headers.authorization||'')
      check(auth.length===expected.length && timingSafeEqual(auth,expected),'请检查裁判令牌',401)
      if(schedule) {
        const data=rows()
        const finished=new Set(data.filter(r=>r.body.status==='final').map(r=>r.body.fixtureId))
        return send(200,{schema,fixtures:list(data).filter(f=>!finished.has(f.id))})
      }
      check(req.headers['content-type']?.split(';')[0]==='application/json','需要 JSON',415)
      const parts=[]
      let size=0
      for await(const chunk of req) {
        size+=chunk.length
        check(size<=1048576,'请求过大',413)
        parts.push(chunk)
      }
      let body
      try { body=JSON.parse(Buffer.concat(parts).toString('utf8')) }
      catch { return send(400,{error:'JSON 无效'}) }
      return send(200,accept(match[1],body))
    } catch(e) {
      if(!e.status) console.error('同步失败',e.code||e.name)
      send(e.status||500,{error:e.status?e.message:'请检查联赛服务'})
    }
  })
  server.on('close',()=>db.close())
  return {server,state,close:()=>db.close()}
}

function settings() {
  const env=process.env
  const demo=process.argv.includes('--demo')
  const base=resolve(env.HFLS_DATA || join(__dirname,'private'))
  const rosters=demo?exampleRosters():JSON.parse(readFileSync(join(base,'players.json'),'utf8'))
  mkdirSync(base,{recursive:true,mode:0o700})
  return {rosters,file:join(base,demo?'practice.sqlite':'season.sqlite'),
    token:demo?'hfls-demo-local-practice-only':env.HFLS_TOKEN,
    showPlayers:demo||env.HFLS_PUBLIC_BOX==='1',demo,bronze:env.HFLS_BRONZE||'pending'}
}
if(require.main===module){
  process.umask(0o077)
  const config=settings()
  const league=createLeague(config)
  if(process.argv.includes('--export')){
    const initial=league.state()
    // Static files must never pretend to keep receiving scores or run the clock.
    for(const [id,snapshot] of Object.entries(initial.scores))
      if(snapshot.status!=='final') delete initial.scores[id]
    const dir=join(__dirname,config.demo?'practice-public':'public')
    mkdirSync(dir,{recursive:true})
    writeFileSync(join(dir,'index.html'),page({initial}))
    league.close()
    console.log('静态赛果已生成',dir)
  } else {
    const port=Number(process.env.PORT||43910)
    const host=config.demo?'127.0.0.1':process.env.HFLS_BIND||'127.0.0.1'
    league.server.listen(port,host,()=>{
      console.log('联赛服务 http://'+host+':'+league.server.address().port+'/   裁判接口 /api/')
      if(config.demo) console.log('仅限本机演示，令牌 '+config.token)
    })
  }
}
module.exports={createLeague,page}
