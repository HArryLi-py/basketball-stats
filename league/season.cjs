const seasonSchedule = [
 ['01.04','一','A','D'], ['01.10','日','A','B'], ['01.12','二','C','D'],
 ['01.13','三','B','C'], ['03.11','四','A','C'], ['03.18','四','B','D'],
 ['03.25','四','第 2 名','第 3 名'], ['04.08','四','第 1 名','资格赛胜者'],
 ['04.15','四','资格赛负者','第 4 名']
].map(([date,day,a,b],i)=>({date,day,a,b,i,year:2027,
 stage:i<6?'循环赛':['资格赛','总决赛','季军赛'][i-6],
 status:i===8?'可选':i<4?'暂定':'拟定'}))
function calculateLeague(schedule, results=[], bronze='pending') {
  const ids=['A','B','C','D']
  const rows=ids.map(id=>({id,gp:0,w:0,l:0,pf:0,pa:0,diff:0,pts:0,rank:null}))
  const byId=Object.fromEntries(rows.map(r=>[r.id,r]))
  const pairs=new Set(), played=[]
  function validate(a,b){
    if(![a,b].every(v=>Number.isSafeInteger(v)&&v>=0)||a===b)
      throw Error('请填写双方非负整数比分，完赛不能平分')
  }
  let reason=''
  for(const {a,b,score,confirmed,forfeit} of schedule){
    const key=[a,b].sort().join('')
    if(!ids.includes(a)||!ids.includes(b)||a===b||pairs.has(key)) throw Error('循环赛对阵重复或无效')
    pairs.add(key)
    if(confirmed!==true)continue
    if(forfeit){
      if(![a,b].includes(forfeit))throw Error('弃权队伍无效')
      byId[forfeit].gp++
      byId[forfeit].forfeits=(byId[forfeit].forfeits||0)+1
      reason='弃权方本场 0 分，对方积分及判定比分待确认'
      continue
    }
    const [x,y]=score||[]
    validate(x,y)
    for(const [id,f,p] of [[a,x,y],[b,y,x]]){
      const r=byId[id]
      r.gp++; r.pf+=f; r.pa+=p; r.diff+=f-p
      r[f>p?'w':'l']++; r.pts+=f>p?2:1
    }
    played.push({a,b,d:x-y})
  }
  const complete=played.length===6
  rows.sort((a,b)=>b.pts-a.pts)
  // 只对完赛后的同分组计算小循环。部分拆分后不猜测重排规则。
  function separate(group,start,level){
    if(group.length===1){group[0].rank=start;return}
    if(level===4){reason='所有条件相同，待组委会及指导教师确认';return}
    const buckets=new Map()
    for(const r of group){
      const value=[r.pts,r.headWins,r.headDiff,r.diff][level]
      if(!buckets.has(value))buckets.set(value,[])
      buckets.get(value).push(r)
    }
    for(const [,part] of [...buckets].sort(([a],[b])=>b-a)){
      if(level>0&&part.length>1&&part.length<group.length)
        reason='同分组部分分出名次，剩余队伍重排方式待确认'
      else separate(part,start,level+1)
      start+=part.length
    }
  }
  if(complete){
    for(const r of rows){
      r.headWins=r.headDiff=0
      for(const {a,b,d} of played){
        if(byId[a].pts!==byId[b].pts||![a,b].includes(r.id))continue
        const margin=a===r.id?d:-d
        r.headDiff+=margin
        if(margin>0)r.headWins++
      }
    }
    separate(rows,1,0)
    rows.sort((a,b)=>b.pts-a.pts||b.headWins-a.headWins||b.headDiff-a.headDiff||
      (a.rank&&b.rank?b.diff-a.diff:0))
  }
  const ready=complete&&!reason
  const [first,second,third,fourth]=ready?rows.map(r=>r.id):[]
  function match(index,a,b){
    const result=results[index]
    if(!result||result.confirmed!==true)return {a,b}
    if(!a||!b||a!==result.a||b!==result.b)throw Error('对阵已变化，请复核后续比分')
    const [x,y]=result.score||[]
    validate(x,y)
    return {a,b,score:[x,y],winner:x>y?a:b,loser:x>y?b:a}
  }
  const q=match(0,second,third)
  const final=match(1,first,q.winner)
  const thirdGame=bronze==='on'?match(2,q.loser,fourth):{}
  let place3=thirdGame.winner
  if(bronze==='off'&&q.winner){
    if(q.winner===third)reason='第三名已进决赛，季军归属待确认'
    else place3=third
  }
  return {rows,ready,reason,first,q,final,thirdGame,place3}
}

const gameNumber = g => 'G'+String(g.i+1).padStart(2,'0')
function seasonState(scores={}, bronze='pending') {
  const playoffs=[]
  const games=seasonSchedule.map(g=>{
    const snapshot=scores[gameNumber(g)]
    const item={...g,iso:g.year+'-'+g.date.replace('.','-'), time:'16:20'}
    if(!snapshot) return item
    const [a,b]=snapshot.teams
    const score=[a.score,b.score]
    const review=snapshot.status==='final' && score[0]===score[1]
    const confirmed=snapshot.status==='final' && !review
    if(g.i>=6 && confirmed) playoffs[g.i-6]={a:a.id,b:b.id,score,confirmed}
    return {...item, snapshot,score,confirmed,review}
  })
  const official=calculateLeague(games.slice(0,6),playoffs,bronze)
  ;[official.q, official.final, official.thirdGame].forEach(({a,b},i)=>{
    if(a) games[6+i].a=a
    if(b) games[6+i].b=b
  })
  for(const g of games){
    if(g.snapshot && (g.snapshot.teams[0].id!==g.a || g.snapshot.teams[1].id!==g.b))
      throw Error('已录入场次的对阵发生变化')
  }
  return {games,official}
}
if(typeof module!=='undefined') module.exports={seasonState,gameNumber,seasonSchedule}
