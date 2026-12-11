'use strict';
window.Meruya = (() => {
  const bucket = 'meruya-dokumen';
  const names = ['retur','returIn','customer','datangBarang'];
  const missing = x => ['', '-', 'N/A', 'BELUM DIISI', 'BELUM ADA'].includes(String(x??'').trim().toUpperCase());
  const zone = {timeZone:'Asia/Jakarta'};
  const day = date => new Intl.DateTimeFormat('sv-SE',zone).format(date);
  const dashboardSite = '2310';
  let client, user, activeSite = null;
  let dashboardAllowed = false;
  const siteMethods = new Set(['getSiteData','getArtikelData','getBinStatus','addRecord','addReturIn','addCustomerOrder','saveDatangBarang']);
  const pending = new Map();
  const $ = id => document.getElementById(id);
  function unwrap(result) {
    if(result.error)throw new Error(result.error.message);
    return result.data;
  }
  function checkConfig(config) {
    const url=String(config?.url||'').trim().replace(/\/+$/,'');
    const key=String(config?.publishableKey||'').trim();
    if(!/^https:\/\/[a-z0-9-]+\.supabase\.co$/i.test(url))throw new Error('Salin Project URL yang berakhiran .supabase.co dari menu Connect.');
    if(!/^sb_publishable_[\w-]+$/.test(key))throw new Error('Gunakan publishable key dari Settings → API Keys, dengan awalan sb_publishable_.');
    return {url,publishableKey:key};
  }
  async function lookup(table,column,input) {
    const code=String(input??'').trim();
    if(!code)return null;
    const value=table==='master_artikel'?code.toUpperCase().replace(/[^A-Z0-9]/g,''):code;
    return unwrap(await client.from(table).select('*').eq(column,value).maybeSingle());
  }
  async function masterLookup(method, args, table, column, code) {
    const response = await client.rpc(method, args);
    if (!activeSite && response.error?.code === 'PGRST202') return lookup(table, column, code);
    return unwrap(response);
  }
  function record(row) {
    const d=row.detail||{}, harga=Number(row.harga), qty=Number(row.qty), total=harga*qty;
    return {...d,rowNumber:row.id,matchKey:String(row.revisi),kategori:row.jenis,jenis:row.jenis==='customer'?'CUSTOMER ORDER':row.jenis==='returIn'?'RETUR IN':row.jenis,
      tanggal:row.tanggal,site:row.kode_site,kodeSite:row.kode_site,namaSite:row.nama_site,branch:row.branch,regional:row.regional,
      noSku:row.sku,skuName:row.nama_artikel,artikel:row.nama_artikel,harga,qty,totalQty:qty,totalHarga:total,totalPrice:total,value:total,
      noSto:row.no_sto||'-',inbound:row.inbound||'-',noInbound:row.inbound||'-',noManifest:row.no_manifest||'-',noTransaksi:row.no_transaksi||'-',
      status:row.status,keperluan:d.kebutuhan,custName:d.namaCust,noTelp:d.noCust,doneFoto:d.foto?'DONE':'PENDING'};
  }
  async function records(kinds,month,site) {
    const results=[];let cursor;
    for(;;){
      let query=client.from('meruya_transaksi').select('*').order('id',{ascending:false}).limit(500);
      if(kinds)query=query.in('jenis',kinds);
      if(site)query=query.eq('kode_site',site);
      if(month){
        const [year,m]=month.split('-').map(Number);
        const nextMonth=new Date(Date.UTC(year,m,1)).toISOString().slice(0,10);
        query=query.gte('tanggal',month+'-01').lt('tanggal',nextMonth);
      }
      if(cursor!==undefined)query=query.lt('id',cursor);
      const page=unwrap(await query);
      if(!page.length)break;
      results.push(...page.map(record));
      cursor=page[page.length-1].id;
    }
    return results;
  }
  async function dashboard(){
    const data=Object.fromEntries(names.map(k=>[k,{records:[],summary:{totalQty:0,totalValue:0,totalTrans:0}}]));
    const e=data.retur;Object.assign(e.summary,{returQty:0,eaQty:0,returValue:0,eaValue:0});
    e.ekspedisiStats=Object.create(null);e.ketStats=Object.create(null);
    data.customer.picStats=Object.create(null);
    for(const r of await records()){
      const group=data[r.kategori],s=group.summary;
      group.records.push(r);s.totalQty+=r.qty;s.totalValue+=r.totalHarga;s.totalTrans++;
      if(r.kategori==='retur'){
        const type=[r.kebutuhan,r.keterangan].map(v=>String(v||'').toUpperCase());
        const kind=type.includes('RETUR')?'retur':type.some(v=>v.startsWith('EA'))?'ea':'';
        if(kind){s[kind+'Qty']+=r.qty;s[kind+'Value']+=r.totalHarga;}
        e.ekspedisiStats[r.ekspedisi]=(e.ekspedisiStats[r.ekspedisi]||0)+1;e.ketStats[r.keterangan]=(e.ketStats[r.keterangan]||0)+1;
      }
      if(r.kategori==='customer')data.customer.picStats[r.pic]=(data.customer.picStats[r.pic]||0)+r.qty;
    }
    data.customer.summary.topPic=Object.entries(data.customer.picStats).sort((a,b)=>b[1]-a[1])[0]?.[0]||'-';
    return data;
  }
  async function workList(mode,site=''){
    const now=new Date(),month=day(now).slice(0,7);
    const periodLabel=now.toLocaleDateString('id-ID',{month:'long',year:'numeric',...zone});
    const kinds=mode==='manifest'?['retur']:mode==='order'?['customer']:['returIn','customer'];
    const rows=await records(kinds,month,site);
    const summary={period:periodLabel,totalCount:0,totalQty:0,pendingCount:0,pendingValue:0,doneCount:0,doneValue:0,missingStoCount:0,missingManifestCount:0,count:0};
    const items=rows.filter(r=>{
      if(mode==='order'){
        summary.totalCount++;summary.totalQty+=r.qty;const k=r.status==='DONE TRX'?'done':'pending';
        summary[k+'Count']++;summary[k+'Value']+=r.totalHarga;return k==='pending';
      }
      r.missingSto=missing(r.noSto);r.missingManifest=missing(r.noManifest);
      if(r.missingSto)summary.missingStoCount++;
      if(r.missingManifest)summary.missingManifestCount++;
      return r.missingSto||(mode==='manifest'?r.missingManifest:missing(r.inbound));
    });
    summary.count=items.length;
    return {success:true,items,summary,count:items.length,period:mode==='order'?month:periodLabel,periodKey:month,periodLabel};
  }
  async function save(kind,payload){
    const {foto,video,...data}=payload;
    const siteCode = String(data.kodeSite ?? data.site ?? '').trim();
    if (!activeSite) throw new Error('Masuk dengan Kode Site terlebih dahulu.');
    if (dashboardAllowed && kind !== 'retur') {
      if (!siteCode || siteCode === dashboardSite) throw new Error('Pilih site asal transaksi.');
    } else if (siteCode !== activeSite.kode_site) {
      throw new Error('Kode Site berbeda dari sesi toko.');
    }
    const files={foto,video};
    // Keep the same UUID on a retry with identical contents, including attachments.
    const digest=async bytes=>Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',bytes)),b=>b.toString(16).padStart(2,'0')).join('');
    const parts=[kind,user,JSON.stringify(data)];
    for(const file of Object.values(files))if(file)parts.push(await digest(await file.arrayBuffer()));
    const signature=await digest(new TextEncoder().encode(JSON.stringify(parts)));
    const retryKey='meruya:retry:'+signature;
    let request=pending.get(signature);
    try{request=request||sessionStorage.getItem(retryKey);}catch(e){}
    const retrying = Boolean(request);
    if(!request)request=crypto.randomUUID();
    pending.set(signature,request);
    try{sessionStorage.setItem(retryKey,request);}catch(e){}
    const complete = count => {
      pending.delete(signature);
      try{sessionStorage.removeItem(retryKey);}catch(e){}
      return {success:true,rowsSaved:count,message:kind==='datangBarang'?'Penerimaan berhasil disimpan.':'Transaksi berhasil disimpan.'};
    };
    const savedReceipt = async () => unwrap(await client.rpc('meruya_hasil_kirim',{p_request:request,p_kode:siteCode}));
    const storage=client.storage.from(bucket),staged=[];
    try {
      if(activeSite && retrying && (foto || video)){
        const count=await savedReceipt();
        if(count>0)return complete(count);
      }
      for(const [name,file] of Object.entries(files)){
        if(!file)continue;
        const path=user+'/'+request+'/'+name;
        const {error}=await storage.upload(path,file,{contentType:file.type,upsert:false});
        if(error && !(Number(error.statusCode??error.status)===409||error.error==='Duplicate'||error.code==='Duplicate'||/already exists/i.test(error.message||''))){
          if(activeSite && retrying) {
            const count=await savedReceipt();
            if(count>0)return complete(count);
          }
          if(staged.length)await storage.remove(staged);
          throw error;
        }
        data[name]=path;staged.push(path);
      }
      const result=await client.rpc('meruya_simpan',{p_request:request,p_jenis:kind,p_data:data});
      if(result.error){
        // A SQL rejection rolls back every line. An uncertain network response may have committed.
        if(result.status>=400 && result.status<500 && staged.length)await storage.remove(staged);
        throw result.error;
      }
      return complete(result.data);
    }catch(error){throw new Error(error.message||'Penyimpanan gagal. Coba kembali.');}
  }
  async function update(mode,data){
    const n=unwrap(await client.rpc('meruya_lengkapi',{p_mode:mode,p_rows:data.selectedRows}));
    return {success:true,rowsUpdated:n,message:n+' baris diperbarui.'};
  }
  const methods={
    getDashboardData:dashboard,
    async getSiteData(code){const r=await masterLookup('meruya_cari_site',{p_kode:code},'master_site','kode_site',code);return r?{success:true,namaSite:r.nama_site,branch:r.branch,regional:r.regional}:{success:false,message:'Site tidak ditemukan.'};},
    async getArtikelData(code){const r=await masterLookup('meruya_cari_artikel',{p_sku:code},'master_artikel','sku',code);return r?{success:true,sku:r.sku,skuName:r.nama_artikel,harga:Number(r.harga)}:{success:false,message:'SKU belum ada di master artikel.'};},
    async getBinStatus(code) {
      return unwrap(await client.rpc('meruya_bin_status', {p_sku: String(code).trim()}));
    },
    addRecord:d=>save('retur',d),addReturIn:d=>save('returIn',d),addCustomerOrder:d=>save('customer',d),saveDatangBarang:d=>save('datangBarang',d),
    getPendingStoInboundAllSites:()=>workList('inbound'),getPendingStoInboundBySite:s=>workList('inbound',s),findStoInboundCandidates:d=>workList('inbound',d?.kodeSite),
    getPendingReturOutStoManifest:()=>workList('manifest'),getCustomerOrderTransactionsBySite:d=>workList('order',d?.kodeSite),
    updateStoInboundForSelected:d=>update('inbound',d),updateReturOutStoManifestForSelected:d=>update('manifest',d),saveCustomerOrderTransactions:d=>update('order',d)
  };
  async function call(method,args){
    if(!user||!Object.hasOwn(methods,method))throw new Error('Sesi atau operasi tidak valid.');
    if(!dashboardAllowed&&!siteMethods.has(method))throw new Error('Menu ini khusus operator.');
    return methods[method](...(args||[]));
  }
  async function documentLink(path){
    if(!user||!dashboardAllowed)throw new Error('Lampiran riwayat hanya tersedia di Dashboard Meruya.');
    const result=unwrap(await client.storage.from(bucket).createSignedUrl(path,120));
    return result.signedUrl;
  }
  function message(value){$('accessMessage').textContent=value;}
  function fixedFields(site, fields){
    for(const [id,key] of Object.entries(fields)){
      const field=$(id);
      field.readOnly=true;
      field.defaultValue=field.value=String(site[key]??'');
    }
  }

  // Kedua formulir menyimpan kode master. Nama, branch dan regional mengikuti pilihan.
  function sourcePicker(id, fields){
    const input=$(id);
    const label=document.querySelector('label[for="'+id+'"]');
    const select=document.createElement('select');
    select.id=id;
    select.required=true;
    label.textContent='Site asal transaksi';
    select.add(new Option('Memuat daftar site…','',true,true));
    input.replaceWith(select);
    const retry=document.createElement('button');
    retry.type='button';
    retry.textContent='Muat ulang daftar site';
    retry.hidden=true;
    select.after(retry);
    return {select, fields, retry};
  }

  function setupSourcePickers(){
    const pickers=[
      sourcePicker('inKodeSite',{inNamaSite:'nama_site'}),
      sourcePicker('datangSite',{datangNamaSite:'nama_site',datangBranch:'branch',datangRegional:'regional'})
    ];
    async function populate(){
      pickers.forEach(({retry})=>{retry.hidden=true;});
      try{
        const rows=unwrap(await client.rpc('meruya_daftar_site_asal'));
        if(!Array.isArray(rows)||!rows.length) throw new Error('Master site asal masih kosong.');
        const byCode=new Map(rows.map(item=>[String(item.kode_site),item]));
        for(const {select,fields} of pickers){
          select.replaceChildren(new Option('Pilih site asal…','',true,true));
          for(const [code,site] of byCode){
            select.add(new Option(code+' · '+site.nama_site,code));
          }
          select.onchange=()=>{
            const site=byCode.get(select.value);
            for(const [id,key] of Object.entries(fields)) $(id).value=site?.[key]??'';
          };
        }
      }catch(error){
        for(const {select,retry} of pickers){
          select.replaceChildren(new Option(error.message||'Daftar site gagal dimuat.','',true,true));
          retry.hidden=false;
        }
      }
    }
    pickers.forEach(({retry})=>{retry.onclick=populate;});
    populate();
  }

  function openSite(session,site){
    activeSite=site;
    user=session.user.id;
    dashboardAllowed=site.kode_site===dashboardSite && site.dashboard===true;
    fixedFields(site,{returKodeSite:'kode_site',returNamaSite:'nama_site',returBranch:'branch',returRegional:'regional'});
    if(dashboardAllowed){
      setupSourcePickers();
    }else{
      fixedFields(site,{inKodeSite:'kode_site',inNamaSite:'nama_site',datangSite:'kode_site',datangNamaSite:'nama_site',datangBranch:'branch',datangRegional:'regional'});
    }
    $('accessGate').hidden=true;
    document.body.classList.remove('meruya-locked');
    window.meruyaPanel.setupSiteNavigation(site,dashboardAllowed);
  }

  async function enterSite(event){
    event.preventDefault();
    const button=$('siteGate').querySelector('button');
    const code=$('entrySite').value.trim();
    if(!code || button.disabled) return;
    button.disabled=true;
    message('Memeriksa Kode Site…');
    try{
      let {session}=unwrap(await client.auth.getSession());
      if(!session?.user.is_anonymous){
        session=unwrap(await client.auth.signInAnonymously()).session;
      }
      const site=unwrap(await client.rpc('meruya_login_site',{p_kode:code}));
      openSite(session,site);
      signalSessionChange();
      message('');
    }catch(e){
      message(/anonymous.*(disabled|not allowed)/i.test(e.message)
        ? 'Aktifkan Allow anonymous sign-ins di pengaturan Supabase.'
        : (e.message.includes('meruya_login_site') ? 'Jalankan pembaruan SQL v11 di Supabase terlebih dahulu.' : e.message));
    }finally{button.disabled=false;}
  }
  async function unlock(session){
    if(!session?.user.is_anonymous) return;
    const code=unwrap(await client.rpc('meruya_kode_aktif'));
    if(!code) return;
    const result=await client.rpc('meruya_login_site',{p_kode:code});
    if(result.error?.code==='42501') {
      unwrap(await client.rpc('meruya_keluar_site'));
    }
    openSite(session,unwrap(result));
  }
  let sessionSignalKey;
  function signalSessionChange(){
    try{localStorage.setItem(sessionSignalKey,crypto.randomUUID());}catch{}
  }
  function configure(config){
    if(!window.supabase?.createClient)throw new Error('Pustaka Supabase gagal dimuat. Periksa koneksi internet dan muat ulang halaman.');
    client=window.supabase.createClient(config.url,config.publishableKey);
    sessionSignalKey='meruya:sesi:'+config.url;
    window.addEventListener('storage',event=>{
      if(event.key===sessionSignalKey) location.reload();
    });
    client.auth.onAuthStateChange((event,session)=>{
      if(user&&(!session||session.user.id!==user)){user=null;location.reload();}
    });
  }
  async function init(){
    const fixed=window.MERUYA_CONFIG||{};
    const localKey='meruya:project:'+location.pathname;
    try {
      let config=fixed.url||fixed.publishableKey?fixed:JSON.parse(localStorage.getItem(localKey)||'null');
      if(config){
        configure(checkConfig(config));$('connectProject').hidden=true;
        $('siteGate').hidden=false;
        $('siteGate').onsubmit=enterSite;
      }
      else{$('connectProject').hidden=false;}
      $('changeProject').hidden=!!(fixed.url||fixed.publishableKey)||!config;
      $('changeProject').onclick=async()=>{if(client)await client.auth.signOut({scope:'local'});localStorage.removeItem(localKey);location.reload();};
      $('connectProject').onsubmit=event=>{
        event.preventDefault();
        try{const c=checkConfig({url:$('projectUrl').value,publishableKey:$('publicKey').value});localStorage.setItem(localKey,JSON.stringify(c));location.reload();}
        catch(e){message(e.message);}
      };
      if(client){
        const {session}=unwrap(await client.auth.getSession());
        await unlock(session);
      }
    }catch(e){message(e.message);}
  }
  async function logout(){
    if(!client)return;
    try{
      unwrap(await client.rpc('meruya_keluar_site'));
      signalSessionChange();
      location.reload();
    }
    catch(e){alert('Gagal keluar: '+e.message);}
  }
  return {init,call,logout,documentLink,get siteMode(){return !dashboardAllowed;}};
})();
