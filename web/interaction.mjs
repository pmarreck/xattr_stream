import assert from 'node:assert/strict'

export async function press(dom,key) {
  const codes = {Enter:13,ArrowLeft:37,ArrowRight:39,Home:36,End:35,Delete:46,Backspace:8,ArrowUp:38,ArrowDown:40}
  const code = codes[key] ? key : 'Key'+key.toUpperCase()
  const text = key==='Enter' ? '\r' : codes[key] ? '' : key
  await dom('Input.dispatchKeyEvent',{type:'keyDown',key,code,text,
    windowsVirtualKeyCode:codes[key] ?? key.toUpperCase().charCodeAt(0)})
  await dom('Input.dispatchKeyEvent',{type:'keyUp',key,code})
}

export async function editPrompt(js,dom,ready) {
  const keys = async (...list)=>{ for (const key of list) await press(dom,key) }
  const cursor = async ()=>{
    const point = await js(`(async()=>{
      await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)))
      const c=document.querySelector('#tty canvas')
      const data=c.getContext('2d').getImageData(0,0,c.width,c.height).data
      for(let i=0;i<data.length;i+=4){
        if(data[i]===240 && data[i+1]===204 && data[i+2]===9) return [(i/4)%c.width,Math.floor(i/4/c.width)]
      }
    })()`)
    assert(point,'missing painted cursor')
    return point
  }
  await js('el("tty").focus({preventScroll:true})')
  const [start,y] = await cursor()
  const cell = start/6
  await keys('r','n','ArrowLeft')
  assert.deepEqual(await cursor(),[start+cell,y])
  await keys('u')
  assert.deepEqual(await cursor(),[start+2*cell,y])
  await keys('Enter')
  await ready('el("step").textContent==="4 / 4"')
  await keys('ArrowUp','Home','ArrowLeft','Backspace')
  assert.equal((await cursor())[0],start)
  await keys('Delete','x','Backspace','r','End','Delete','ArrowRight')
  assert.equal((await cursor())[0],start+3*cell)
  await keys('Home','ArrowDown')
  assert.equal((await cursor())[0],start)
  await keys('r','n','ArrowLeft')
  await js(`(()=>{const data=new DataTransfer(); data.setData('text/plain','u\\n')
    el("tty").dispatchEvent(new ClipboardEvent('paste',{clipboardData:data,bubbles:true,cancelable:true}))})()`)
  assert.equal((await cursor())[0],start+2*cell)
  await keys('Enter')
  await ready('el("message").textContent.includes("Verified 4")')
  await keys('ArrowUp')
  assert.equal((await cursor())[0],start+3*cell)
  await keys('ArrowDown')
  await keys(...'x'.repeat(70))
  await ready('document.activeElement===el("tty") || el("tty").contains(document.activeElement)')
  const before = await cursor()
  await dom('Emulation.setDeviceMetricsOverride',{width:320,height:844,deviceScaleFactor:1,mobile:false})
  await ready('document.querySelector("#tty canvas").clientWidth<300')
  const wrapped = await cursor()
  assert.notDeepEqual(wrapped,before)
  await keys('ArrowLeft')
  assert.notDeepEqual(await cursor(),wrapped)
  await keys('ArrowRight')
  await dom('Emulation.setDeviceMetricsOverride',{width:1360,height:1180,deviceScaleFactor:1,mobile:false})
  await ready('document.querySelector("#tty canvas").clientWidth>300')
  assert.deepEqual(await cursor(),before)
  await dom('Emulation.setEmulatedMedia',{features:[{name:'prefers-reduced-motion',value:'reduce'}]})
  assert.deepEqual(await js('blockFrames()'),[true,true,true])
  await dom('Emulation.setEmulatedMedia',{features:[]})
  console.log('Middle insertion, boundary keys, paste, history, wrapping and reduced motion passed')
}

export async function checkCli(js,dom,ready) {
  const run = async (args,stdin,code)=>{
    await js(`setField('command',${JSON.stringify(args)}); setField('stdin',${JSON.stringify(stdin)}); el('execute').click()`)
    await ready(`el('message').textContent===${JSON.stringify('xattr-stream '+args+' · exit '+code)} && el('result')?.querySelector('b').textContent==='Exit ${code}'`)
    return js(`[el('stdout').textContent,el('stderr').textContent]`)
  }
  assert.deepEqual(await run('put photo.jpg title','winter sky',0),['',''])
  assert.deepEqual(await run('--json len photo.jpg title','',0),['{"len":10}\n',''])
  assert.match((await run('load','bad JSON',1))[1],/line 1: XS_INVALID_ARGUMENT/)
  assert.match((await run('get --badflag photo.jpg title','',2))[1],/unknown option '--badflag'/)
  assert.deepEqual(await run('get photo.jpg title','',0),['winter sky',''])
  await js(`el('command').focus(); el('command').setSelectionRange(2,2)`)
  await press(dom,'ArrowLeft')
  await press(dom,'x')
  assert.equal(await js('el("command").value'),'gxet photo.jpg title')
  console.log('CLI stdin, novel flags, exit codes, diagnostics, recovery and native field editing passed')
}
