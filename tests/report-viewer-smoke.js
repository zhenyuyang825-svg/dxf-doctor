
(async()=>{
 const $=id=>document.getElementById(id), checks=[];
 const check=(name,pass)=>checks.push({name,pass:!!pass});
 const click=id=>$(id).click();
 function load(obj){$('jsonInput').value=JSON.stringify(obj);click('loadBtn')}
 const base={schema_version:1,source_name:'sample.dxf',entity_counts:{LINE:2},issues:[{rule_id:'RULE_A',severity:'warning',message:'testing',entity_handle:null,layer:'legacy',line:null,suggestion:'review'}]};
 check('initial empty',$('reportSection').hidden);
 click('demoBtn');check('demo flagged',!$('demoTag').hidden&&$('issueList').children.length===3);
 $('sevFilter').value='warning';$('sevFilter').dispatchEvent(new Event('change'));check('severity filter',$('filterInfo').textContent.includes('1 / 3'));
 $('searchInput').value='no match';$('searchInput').dispatchEvent(new Event('input'));check('search filter',$('filterInfo').textContent.includes('0 / 3'));
 click('clearBtn');check('clear resets',$('reportSection').hidden&&$('jsonInput').value===''&&$('sevFilter').value==='all');
 load(base);check('valid JSON',!$('reportSection').hidden&&$('sourceLabel').textContent.includes('sample.dxf')&&$('issueList').children.length===1);
 load({...base,issues:[]});check('empty issues',$('issueList').textContent.includes('未包含'));
 $('jsonInput').value='bad{';click('loadBtn');check('invalid json reports error',$('statusBox').classList.contains('err')&&$('reportSection').hidden);
 load({...base,schema_version:2});check('schema invalid',$('statusBox').classList.contains('err'));
 load({...base,entity_counts:{LINE:-1}});check('negative count rejected',$('statusBox').classList.contains('err'));
 window.injected=false;load({...base,source_name:'<img src=x onerror="window.injected=true">',issues:[{...base.issues[0],message:'window.injected=true<\/script>'}]});
 check('hostile text safe',!window.injected&&!$('sourceLabel').querySelector('img')&&$('sourceLabel').textContent.includes('<img'));
 click('clearBtn');const dt=new DataTransfer();dt.items.add(new File([JSON.stringify(base)],'file.json',{type:'application/json'}));$('fileInput').files=dt.files;$('fileInput').dispatchEvent(new Event('change'));
 await new Promise(r=>setTimeout(r,200));
 check('local file imported',!$('reportSection').hidden&&$('sourceLabel').textContent.includes('sample.dxf'));
 const out=document.createElement('pre');out.id='TEST-RESULT';out.textContent=JSON.stringify({passed:checks.filter(x=>x.pass).length,total:checks.length,checks});document.body.append(out);
 document.title=checks.every(x=>x.pass)?'PASS':'FAIL';
})();
