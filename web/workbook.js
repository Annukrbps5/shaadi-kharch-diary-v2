'use strict';
// Minimal, uncompressed OOXML. Text is stored as inline strings, including formula-looking account notes.
window.VivahWorkbook=(()=>{
 const bytes=s=>new TextEncoder().encode(s);
 const xml=value=>String(value??'').replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f]/g,'').replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;');
 const mime='application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
 const crcTable=Uint32Array.from({length:256},(_,n)=>{for(let j=0;j<8;j++)n=(n&1?0xedb88320:0)^(n>>>1);return n>>>0});
 function zip(files){const local=[],directory=[];let offset=0;
   function header(size,entries){const b=new Uint8Array(size),view=new DataView(b.buffer);for(const [start,width,value] of entries)view[width===2?'setUint16':'setUint32'](start,value,true);return b}
   for(const [name,content] of files){const key=bytes(name),data=bytes(content);let crc=0xffffffff;
     for(const n of data)crc=crcTable[(crc^n)&255]^(crc>>>8);crc=(crc^0xffffffff)>>>0;
     const head=header(30,[[0,4,0x04034b50],[4,2,20],[12,2,33],[14,4,crc],[18,4,data.length],[22,4,data.length],[26,2,key.length]]);
     local.push(head,key,data);
     directory.push(header(46,[[0,4,0x02014b50],[4,2,20],[6,2,20],[14,2,33],[16,4,crc],[20,4,data.length],[24,4,data.length],[28,2,key.length],[42,4,offset]]),key);
     offset+=head.length+key.length+data.length;
   }
   const length=directory.reduce((a,b)=>a+b.length,0);
   return new Blob([...local,...directory,header(22,[[0,4,0x06054b50],[8,2,files.length],[10,2,files.length],[12,4,length],[16,4,offset]])],{type:mime});
 }
 function column(n){let s='';do{s=String.fromCharCode(65+n%26)+s;n=Math.floor(n/26)-1}while(n>=0);return s}
 function build(rows){
   const root='http://schemas.openxmlformats.org',ns=root+'/spreadsheetml/2006/main',rels=root+'/officeDocument/2006/relationships',pkg=root+'/package/2006/relationships';
   const sheet='<worksheet xmlns="'+ns+'"><sheetData>'+rows.map((r,i)=>'<row r="'+(i+1)+'">'+r.map((v,j)=>{const ref=column(j)+(i+1);return Number.isFinite(v)?'<c r="'+ref+'"><v>'+v+'</v></c>':'<c r="'+ref+'" t="inlineStr"><is><t xml:space="preserve">'+xml(v)+'</t></is></c>'}).join('')+'</row>').join('')+'</sheetData></worksheet>';
   return zip([['[Content_Types].xml','<Types xmlns="'+root+'/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>'],['_rels/.rels','<Relationships xmlns="'+pkg+'"><Relationship Id="rId1" Type="'+rels+'/officeDocument" Target="xl/workbook.xml"/></Relationships>'],['xl/workbook.xml','<workbook xmlns="'+ns+'" xmlns:r="'+rels+'"><sheets><sheet name="Wedding ledger" sheetId="1" r:id="rId1"/></sheets></workbook>'],['xl/_rels/workbook.xml.rels','<Relationships xmlns="'+pkg+'"><Relationship Id="rId1" Type="'+rels+'/worksheet" Target="worksheets/sheet1.xml"/></Relationships>'],['xl/worksheets/sheet1.xml',sheet]]);
 }
 async function save(rows){const blob=build(rows);if(window.DiaryAndroid){const r=new FileReader();r.onload=()=>DiaryAndroid.saveWorkbook(String(r.result).split(',')[1]);r.readAsDataURL(blob);return}
   const a=document.createElement('a'),url=URL.createObjectURL(blob);a.href=url;a.download='shaadi-wedding-ledger.xlsx';a.click();setTimeout(()=>URL.revokeObjectURL(url),1500)}
 return {build,save};
})();