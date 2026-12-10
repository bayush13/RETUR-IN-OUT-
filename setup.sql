-- Jalankan seluruh file di SQL Editor proyek Meruya dengan peran pengelola.
begin;

do $master$
begin
  if to_regclass('public."MASTER SITE"') is null then
    create table if not exists public.master_site (
      kode_site text primary key, nama_site text not null, branch text, regional text
    );
  end if;
  if to_regclass('public."MASTER ARTICLE"') is null then
    create table if not exists public.master_artikel (
      sku text primary key, nama_artikel text not null, harga numeric(18,2) not null check (harga >= 0)
    );
  end if;
end $master$;
create table if not exists public.meruya_operator (
  user_id uuid primary key references auth.users(id) on delete cascade
);
create table if not exists public.meruya_transaksi (
  id bigint generated always as identity primary key,
  request_id uuid not null,
  baris integer not null,
  pembuat uuid not null,
  jenis text not null check (jenis in ('retur','returIn','customer','datangBarang')),
  dibuat timestamptz not null default now(),
  tanggal date not null,
  kode_site text not null,
  nama_site text not null, branch text, regional text,
  sku text, nama_artikel text,
  qty integer not null check (qty > 0), harga numeric(18,2) not null default 0,
  no_sto text, inbound text, no_manifest text, no_transaksi text,
  status text not null, detail jsonb not null default '{}'::jsonb,
  revisi integer not null default 1, unique (request_id, baris)
);
create index if not exists meruya_transaksi_periode on public.meruya_transaksi(tanggal,jenis);
alter table public.meruya_operator enable row level security;
alter table public.meruya_transaksi enable row level security;
revoke all on public.meruya_operator, public.meruya_transaksi from public, anon, authenticated;
grant select on public.meruya_operator, public.meruya_transaksi to authenticated;
drop policy if exists meruya_akun_sendiri on public.meruya_operator;
create policy meruya_akun_sendiri on public.meruya_operator for select to authenticated using (user_id = (select auth.uid()));
create or replace function public.meruya_aktif() returns boolean language sql stable security invoker set search_path = '' as $$
 select exists(select 1 from public.meruya_operator where user_id = (select auth.uid()))
$$;
revoke all on function public.meruya_aktif() from public,anon,authenticated;
grant execute on function public.meruya_aktif() to authenticated;
do $master_access$
begin
  if to_regclass('public."MASTER SITE"') is null then
    alter table public.master_site enable row level security;
    revoke all on public.master_site from public, anon, authenticated;
    grant select on public.master_site to authenticated;
    drop policy if exists meruya_baca_site on public.master_site;
    create policy meruya_baca_site on public.master_site for select to authenticated using ((select public.meruya_aktif()));
  elsif exists (
    select 1 from pg_constraint where conrelid='public.meruya_transaksi'::regclass and contype='f'
      and conname='meruya_transaksi_kode_site_fkey' and confrelid=to_regclass('public.master_site')
  ) then
    -- Instalasi lama memakai FK ke master huruf kecil. Simpan kini memvalidasi ke master impor.
    alter table public.meruya_transaksi drop constraint meruya_transaksi_kode_site_fkey;
  end if;

  if to_regclass('public."MASTER ARTICLE"') is null then
    alter table public.master_artikel enable row level security;
    revoke all on public.master_artikel from public, anon, authenticated;
    grant select on public.master_artikel to authenticated;
    drop policy if exists meruya_baca_artikel on public.master_artikel;
    create policy meruya_baca_artikel on public.master_artikel for select to authenticated using ((select public.meruya_aktif()));
  elsif exists (
    select 1 from pg_constraint where conrelid='public.meruya_transaksi'::regclass and contype='f'
      and conname='meruya_transaksi_sku_fkey' and confrelid=to_regclass('public.master_artikel')
  ) then
    -- Instalasi lama memakai FK ke master huruf kecil. Simpan kini memvalidasi ke master impor.
    alter table public.meruya_transaksi drop constraint meruya_transaksi_sku_fkey;
  end if;
end $master_access$;
-- Master yang diimpor pengguna tetap memakai nama dan kolom aslinya.
create or replace function public.meruya_cari_site(p_kode text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare hasil jsonb;
begin
  if not public.meruya_aktif() then raise exception 'Akun belum terdaftar sebagai operator.'; end if;
  if to_regclass('public."MASTER SITE"') is not null then
    select distinct jsonb_build_object('kode_site',s."Site",'nama_site',s."Name",'branch',s."Branch",'regional',s."Regional")
      into strict hasil from public."MASTER SITE" s where s."Site"=trim(p_kode);
  else
    select to_jsonb(s) into strict hasil from public.master_site s where s.kode_site=trim(p_kode);
  end if;
  return hasil;
exception
  when no_data_found then return null;
  when too_many_rows then raise exception 'Ada beberapa data toko berbeda untuk kode site ini.';
end $$;

create or replace function public.meruya_cari_artikel(p_sku text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  sku_input text := trim(p_sku);
  hasil jsonb; nama text; harga_teks text; harga_barang numeric;
begin
  if not public.meruya_aktif() then raise exception 'Akun belum terdaftar sebagai operator.'; end if;
  if to_regclass('public."MASTER ARTICLE"') is not null then
    if sku_input is null or sku_input !~ '^[0-9]{1,19}$' then return null; end if;
    if sku_input::numeric > 9223372036854775807 then return null; end if;
    select distinct trim(a."Article Description"), trim(a."Loc Amount")
      into strict nama, harga_teks from public."MASTER ARTICLE" a where a."Article" = sku_input::bigint;
    if nullif(nama,'') is null then raise exception 'Nama artikel belum diisi di MASTER ARTICLE.'; end if;
    harga_teks := regexp_replace(regexp_replace(harga_teks, '[[:space:]]', '', 'g'), '^Rp[.]?', '', 'i');
    if harga_teks ~ '^[0-9]{1,3}([.][0-9]{3})+(,[0-9]{1,2})?$' then
      harga_teks := replace(replace(harga_teks,'.',''),',','.');
    elsif harga_teks ~ '^[0-9]{1,3}(,[0-9]{3})+([.][0-9]{1,2})?$' then
      harga_teks := replace(harga_teks,',','');
    elsif harga_teks ~ '^[0-9]+([.,][0-9]{1,2})?$' then
      harga_teks := replace(harga_teks,',','.');
    else
      raise exception 'Harga artikel di Loc Amount kosong atau formatnya belum dikenali.';
    end if;
    harga_barang := harga_teks::numeric(18,2);
    return jsonb_build_object('sku',sku_input::bigint::text,'nama_artikel',nama,'harga',harga_barang);
  end if;
  select to_jsonb(a) into hasil from public.master_artikel a where a.sku=sku_input;
  if not found then
    select to_jsonb(a) into strict hasil from public.master_artikel a
      where a.sku=regexp_replace(upper(sku_input), '[^A-Z0-9]', '', 'g');
  end if;
  return hasil;
exception
  when no_data_found then return null;
  when too_many_rows then raise exception 'Nama atau harga SKU ini berbeda antarbaris di MASTER ARTICLE.';
end $$;

create or replace function public.meruya_bin_status(p_sku text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare kode text := trim(p_sku); hasil jsonb;
begin
  if not public.meruya_aktif() then raise exception 'Akun belum terdaftar sebagai operator.'; end if;
  if to_regclass('public."INVENTORY"') is null then raise exception 'Tabel INVENTORY belum tersedia.'; end if;
  if kode is null or kode !~ '^[0-9]{1,19}$' then return '[]'::jsonb; end if;
  if kode::numeric > 9223372036854775807 then return '[]'::jsonb; end if;
  select coalesce(jsonb_agg(jsonb_build_object('bin',bin,'status',status) order by bin,status),'[]'::jsonb)
    into hasil from (
      select distinct nullif(trim(i."Bin Code"),'') as bin, nullif(trim(i."Bin Status"),'') as status
      from public."INVENTORY" i where i."SKU Code"=kode::bigint
    ) b;
  return hasil;
end $$;
revoke all on function public.meruya_cari_site(text), public.meruya_cari_artikel(text), public.meruya_bin_status(text) from public, anon, authenticated;
grant execute on function public.meruya_cari_site(text), public.meruya_cari_artikel(text), public.meruya_bin_status(text) to authenticated;

drop policy if exists meruya_baca_transaksi on public.meruya_transaksi;
create policy meruya_baca_transaksi on public.meruya_transaksi for select to authenticated using ((select public.meruya_aktif()));

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('meruya-dokumen','meruya-dokumen',false,15728640,array['image/jpeg','video/mp4','video/webm','video/quicktime','video/3gpp','video/x-m4v'])
on conflict(id) do update set public=false,file_size_limit=excluded.file_size_limit,allowed_mime_types=excluded.allowed_mime_types;
drop policy if exists meruya_baca_dokumen on storage.objects;
create policy meruya_baca_dokumen on storage.objects for select to authenticated
using (bucket_id='meruya-dokumen' and (select public.meruya_aktif()));
drop policy if exists meruya_tambah_dokumen on storage.objects;
create policy meruya_tambah_dokumen on storage.objects for insert to authenticated with check (
 bucket_id='meruya-dokumen' and (select public.meruya_aktif()) and (storage.foldername(name))[1]=(select auth.uid())::text
);
drop policy if exists meruya_bersih_dokumen on storage.objects;
create policy meruya_bersih_dokumen on storage.objects for delete to authenticated using (
 bucket_id='meruya-dokumen' and (select public.meruya_aktif()) and (storage.foldername(name))[1]=(select auth.uid())::text
 and not exists(select 1 from public.meruya_transaksi t where t.pembuat=auth.uid()
   and t.request_id::text=(storage.foldername(storage.objects.name))[2])
);

create or replace function public.meruya_simpan(p_request uuid, p_jenis text, p_data jsonb)
returns integer language plpgsql security definer set search_path = '' as $$
declare
 actor uuid := auth.uid(); toko jsonb; art jsonb;
 jenis_baru text := p_jenis; tgl date := (now() at time zone 'Asia/Jakarta')::date;
 extra jsonb; item jsonb; lampiran text; jalur text; butuh text;
 jumlah integer; urut integer := 0; site_input text;
begin
 if not public.meruya_aktif() then raise exception 'Akun belum terdaftar sebagai operator.'; end if;
 if p_request is null or p_data is null or p_jenis is null or p_jenis not in ('retur','returIn','customer','datangBarang') then raise exception 'Permintaan transaksi tidak valid.'; end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_request::text,0));
 if exists(select 1 from public.meruya_transaksi where request_id=p_request) then
   select count(*) into urut from public.meruya_transaksi where pembuat=actor and request_id=p_request;
   if urut=0 then raise exception 'ID permintaan tidak valid.'; end if;
   return urut;
 end if;
 site_input:=trim(coalesce(p_data->>'kodeSite',p_data->>'site',''));
 toko := public.meruya_cari_site(site_input);
 if toko is null then raise exception 'Kode site belum ada di master toko.'; end if;
 butuh := upper(trim(coalesce(p_data->>'keperluan',p_data->>'kebutuhan','')));
 if jenis_baru in ('returIn','customer') then
   if butuh not in ('REQ CUST','STOCK','BORONGAN','TUKER MODEL/SIZE') then raise exception 'Pilih kebutuhan transaksi.'; end if;
   jenis_baru:=case when butuh='REQ CUST' then 'customer' else 'returIn' end;
   if coalesce(p_data->>'ekspedisi','') not in ('JNE','SELFSHIFT','GOSEND') then raise exception 'Pilih ekspedisi.'; end if;
   if jenis_baru='customer' and (trim(coalesce(p_data->>'namaCustomer',''))='' or trim(coalesce(p_data->>'noCustomer',''))='') then
     raise exception 'Isi nama dan telepon pelanggan.';
   end if;
 end if;
 extra:=jsonb_build_object('kebutuhan',butuh,'ekspedisi',p_data->>'ekspedisi','pic',p_data->>'pic','keterangan',p_data->>'keterangan','reqByName',p_data->>'reqByName');
 if jenis_baru='customer' then extra:=extra||jsonb_build_object('namaCust',p_data->>'namaCustomer','noCust',p_data->>'noCustomer'); end if;
 if jenis_baru='datangBarang' then
   tgl:=nullif(p_data->>'tanggal','')::date;
   jumlah:=(p_data->>'totalQty')::integer;
   if tgl is null or jumlah is null or jumlah<1 or trim(coalesce(p_data->>'noSto',''))='' or trim(coalesce(p_data->>'noDn',''))=''
      or trim(coalesce(p_data->>'noInbound',''))='' then raise exception 'Lengkapi tanggal, STO, DN, Inbound dan Qty penerimaan.'; end if;
   extra:=extra||jsonb_build_object('noDn',p_data->>'noDn','kondisiKoli',p_data->>'kondisiKoli','kesesuaian',p_data->>'kesesuaian','putaway',p_data->>'putaway',
     'yangBertugas',p_data->>'yangBertugas','namaKurir',p_data->>'namaKurir','noPlatKendaraan',p_data->>'noPlatKendaraan');
   foreach lampiran in array array['foto','video'] loop
     jalur:=p_data->>lampiran;
     if nullif(jalur,'') is not null then
       if jalur<>(actor::text||'/'||p_request::text||'/'||lampiran) or not exists(select 1 from storage.objects where bucket_id='meruya-dokumen' and name=jalur)
       then raise exception 'Lampiran penerimaan belum tersedia.'; end if;
       extra:=extra||jsonb_build_object(lampiran,jalur);
     end if;
   end loop;
   insert into public.meruya_transaksi(request_id,baris,pembuat,jenis,tanggal,kode_site,nama_site,branch,regional,qty,no_sto,inbound,status,detail)
   values(p_request,1,actor,jenis_baru,tgl,toko->>'kode_site',toko->>'nama_site',toko->>'branch',toko->>'regional',jumlah,trim(p_data->>'noSto'),trim(p_data->>'noInbound'),'RECEIVED',extra);
   return 1;
 end if;
 if jsonb_typeof(p_data->'items') is distinct from 'array' then raise exception 'Daftar SKU tidak valid.'; end if;
 for item in select value from jsonb_array_elements(p_data->'items') loop
   art := public.meruya_cari_artikel(item->>'noSku');
   if art is null then raise exception 'SKU % belum ada di master artikel.',item->>'noSku'; end if;
   jumlah:=(item->>'qty')::integer;
   if jumlah is null or jumlah<1 then raise exception 'Qty harus lebih dari nol.'; end if;
   urut:=urut+1;
   insert into public.meruya_transaksi(request_id,baris,pembuat,jenis,tanggal,kode_site,nama_site,branch,regional,sku,nama_artikel,qty,harga,no_sto,inbound,no_manifest,status,detail)
   values(p_request,urut,actor,jenis_baru,tgl,toko->>'kode_site',toko->>'nama_site',toko->>'branch',toko->>'regional',art->>'sku',art->>'nama_artikel',jumlah,(art->>'harga')::numeric,
     nullif(trim(p_data->>'noSto'),'-'),nullif(trim(p_data->>'inbound'),'-'),nullif(trim(p_data->>'noManifest'),'-'),
     case when jenis_baru='customer' then 'PENDING' else 'RECEIVED' end,extra);
 end loop;
 if urut=0 then raise exception 'Isi minimal satu artikel.'; end if;
 return urut;
end $$;

create or replace function public.meruya_lengkapi(p_mode text,p_rows jsonb) returns integer
language plpgsql security definer set search_path = '' as $$
declare item jsonb; r public.meruya_transaksi%rowtype; s text; n text; j integer:=0;
 awal date:=date_trunc('month',now() at time zone 'Asia/Jakarta')::date;
begin
 if not public.meruya_aktif() then raise exception 'Akun belum terdaftar sebagai operator.'; end if;
 if p_mode is null or p_mode not in ('manifest','inbound','order') or jsonb_typeof(p_rows) is distinct from 'array' then raise exception 'Pilihan tidak valid.'; end if;
 for item in select value from jsonb_array_elements(p_rows) order by (value->>'rowNumber')::bigint loop
   select * into r from public.meruya_transaksi where id=(item->>'rowNumber')::bigint for update;
   if not found or (item->>'matchKey') is distinct from r.revisi::text or r.tanggal<awal or r.tanggal>=awal+interval '1 month'
   then raise exception 'Data berubah atau di luar periode. Muat ulang daftar.'; end if;
   if p_mode='order' then
     n:=nullif(trim(item->>'noTransaksi'),'');
     if r.jenis<>'customer' or r.status='DONE TRX' or n is null or n='-' then raise exception 'Periksa status dan nomor transaksi.'; end if;
     update public.meruya_transaksi set status='DONE TRX',no_transaksi=n,revisi=revisi+1 where id=r.id;
   else
     if (p_mode='manifest' and r.jenis<>'retur') or (p_mode='inbound' and r.jenis not in ('returIn','customer')) then raise exception 'Jenis transaksi tidak sesuai.'; end if;
     s:=nullif(trim(item->>'noSto'),'');
     n:=nullif(trim(item->>(case when p_mode='manifest' then 'noManifest' else 'inbound' end)),'');
     if coalesce(upper(r.no_sto),'') not in ('','-','N/A','BELUM ADA','BELUM DIISI') or upper(coalesce(s,'')) in ('','-','N/A','BELUM ADA','BELUM DIISI') then s:=null; end if;
     if coalesce(upper(case when p_mode='manifest' then r.no_manifest else r.inbound end),'') not in ('','-','N/A','BELUM ADA','BELUM DIISI') or upper(coalesce(n,'')) in ('','-','N/A','BELUM ADA','BELUM DIISI') then n:=null; end if;
     if s is null and n is null then raise exception 'Isi setidaknya satu nomor yang masih kosong.'; end if;
     update public.meruya_transaksi set no_sto=coalesce(s,no_sto),no_manifest=case when p_mode='manifest' then coalesce(n,no_manifest) else no_manifest end,
       inbound=case when p_mode='inbound' then coalesce(n,inbound) else inbound end,revisi=revisi+1 where id=r.id;
   end if;
   j:=j+1;
 end loop;
 if j=0 then raise exception 'Pilih minimal satu baris.'; end if;
 return j;
end $$;
revoke all on function public.meruya_simpan(uuid,text,jsonb),public.meruya_lengkapi(text,jsonb) from public,anon,authenticated;
grant execute on function public.meruya_simpan(uuid,text,jsonb),public.meruya_lengkapi(text,jsonb) to authenticated;
commit;
