import {DurableObject} from 'cloudflare:workers'
import protocol from '../protocol.cjs'
import season from '../season.cjs'
import sizes from '../联赛设计/team_sizes.json'
const {schema,readRosters,fixtures,publicState,validate,check}=protocol
const {seasonState}=season
const encoder=new TextEncoder()
function reply(data,status=200){
  return Response.json(data,{status,headers:{'cache-control':'no-store','x-content-type-options':'nosniff'}})
}
function failure(e){
  if(e.status>=400 && e.status<500)return reply({error:e.message},e.status)
  console.error('League service error',e.name)
  return reply({error:'联赛同步暂不可用'},503)
}

export class LeagueSeason extends DurableObject {
  constructor(ctx,env){
    super(ctx,env)
    this.sql=ctx.storage.sql
    this.sql.exec('CREATE TABLE IF NOT EXISTS scores (fixture TEXT PRIMARY KEY, body TEXT NOT NULL, teams TEXT NOT NULL)')
    this.sql.exec('CREATE TABLE IF NOT EXISTS registration (id INTEGER PRIMARY KEY CHECK(id=1), body TEXT NOT NULL)')
    this.bronze=env.HFLS_BRONZE||'pending'
    check(['pending','on','off'].includes(this.bronze),'季军赛设置无效')
    this.showPlayers=env.HFLS_PUBLIC_BOX==='1'
  }
  rows(){
    return this.sql.exec('SELECT body,teams FROM scores ORDER BY fixture').toArray()
      .map(r=>({body:JSON.parse(r.body),teams:JSON.parse(r.teams)}))
  }
  publicScores(){
    return {...publicState(this.rows(),this.bronze,false,this.showPlayers),
      referee:!this.env.HFLS_KEY_DIGEST?'disabled':this.roster()?'ready':'setup'}
  }
  roster(){
    return this.env.HFLS_PLAYERS||this.sql.exec('SELECT body FROM registration WHERE id=1').toArray()[0]?.body
  }
  register(numbers){
    // The first registration is immutable. Do not accept names or user-provided IDs.
    check(!this.roster()&&!this.rows().length,'已登记，请在裁判端刷新赛程',409)
    const roster={}
    for(const [team,count] of Object.entries(sizes)){
      const values=numbers?.[team]
      check(Array.isArray(values)&&values.length===count,team+' 队应登记 '+count+' 人')
      roster[team]=values.map((number,i)=>{
        check(typeof number==='string'&&/^\d{1,2}$/.test(number),'请使用一到两位球衣号码')
        return {id:team+'-'+(i+1),number}
      })
    }
    readRosters(roster)
    this.sql.exec('INSERT INTO registration(id,body) VALUES(1,?)',JSON.stringify(roster))
    return {status:201,data:{schema,registered:true}}
  }
  schedule(data){
    const source=this.roster()
    if(!source)return []
    const roster=readRosters(JSON.parse(source))
    return fixtures(roster,data,this.bronze,false)
  }
  async handle(id,raw){
    try{
      if(id==='registration')return this.register(raw)
      const data=this.rows()
      const list=this.schedule(data)
      if(!id){
        // An already bound phone can resume by uploading its saved game ID.
        const claimed=new Set(data.map(r=>r.body.fixtureId))
        return {status:200,data:{schema,registrationRequired:!this.roster(),fixtures:list.filter(f=>!claimed.has(f.id))}}
      }
      const fixture=list.find(f=>f.id===id)
      check(fixture,'场次未开放或对阵未定',409)
      const body=validate(raw,fixture)
      const {fixtureId,gameId,revision}=body
      const old=data.find(r=>r.body.fixtureId===id)?.body
      const payload=JSON.stringify(body)
      if(!old||JSON.stringify(old)!==payload){
        check(!old||(old.gameId===gameId&&old.revision<revision&&old.status!=='final'),'版本冲突或终场已锁定',409)
        // One season object handles all games. No asynchronous gap between
        // the version check, playoff validation and the single SQLite write.
        const projected=publicState(data,this.bronze,false,false).scores
        projected[id]=body
        seasonState(projected,this.bronze)
        this.sql.exec('INSERT INTO scores(fixture,body,teams) VALUES(?,?,?) ON CONFLICT(fixture) DO UPDATE SET body=excluded.body',
          id,payload,JSON.stringify(fixture.teams))
      }
      return {status:200,data:{fixtureId,gameId,revision}}
    }catch(e){
      if(e.status>=400&&e.status<500)return {status:e.status,data:{error:e.message}}
      throw e
    }
  }
}
export default {
  async fetch(request,env,ctx){
    try{
      const url=new URL(request.url)
      if(url.protocol==='http:' && url.hostname==='hfls.harryli.top'){
        url.protocol='https:'
        return Response.redirect(url.href,308)
      }
      const path=url.pathname
      if(!path.startsWith('/api/')){
        const asset=await env.ASSETS.fetch(request)
        const response=new Response(asset.body,asset)
        response.headers.set('Content-Security-Policy',"default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; frame-ancestors 'none'; base-uri 'none'; form-action 'none'")
        response.headers.set('Referrer-Policy','no-referrer')
        return response
      }
      const league=()=>(env.SEASONS||ctx.exports.LeagueSeason).getByName('hfls-2026-27')
      if(path==='/api/v1/public' && request.method==='GET'){
        return reply(await league().publicScores())
      }
      const schedule=request.method==='GET' && path==='/api/v1/fixtures'
      const register=request.method==='PUT' && path==='/api/v1/registration'
      const match=path.match(/^\/api\/v1\/fixtures\/(G0[1-9])\/score$/)
      if(!schedule&&!register&&!(request.method==='PUT'&&match))return reply({error:'未找到页面'},404)
      const digest=env.HFLS_KEY_DIGEST
      const auth=request.headers.get('Authorization')||''
      if(!/^[a-f0-9]{64}$/.test(digest)||!/^Bearer [!-~]{24,1024}$/.test(auth))
        return reply({error:'需要裁判授权'},401)
      const expected=Uint8Array.from(digest.match(/../g),h=>parseInt(h,16))
      const actual=await crypto.subtle.digest('SHA-256',encoder.encode(auth.slice(7)))
      if(!crypto.subtle.timingSafeEqual(actual,expected))
        return reply({error:'需要裁判授权'},401)
      let body=null
      if(!schedule){
        check(request.headers.get('content-type')?.split(';')[0]==='application/json','需要 JSON',415)
        const size=Number(request.headers.get('content-length'))
        check(size>0&&size<=(register?4096:1048576),'请求长度无效',413)
        try{body=await request.json()}catch{return reply({error:'JSON 无效'},400)}
      }
      const result=await league().handle(register?'registration':match?.[1]||null,body)
      return reply(result.data,result.status)
    }catch(e){return failure(e)}
  }
}
