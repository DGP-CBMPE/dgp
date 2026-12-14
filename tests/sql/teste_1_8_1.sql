-- Testes da versão 1.8.1 (residência) — banco de TESTE; tudo é desfeito no fim (rollback)
\set ON_ERROR_STOP 0
\pset pager off
\pset format unaligned
\pset tuples_only on
begin;
create or replace function pg_temp.como(p_email text) returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', json_build_object('sub', (select id from auth.users where email = p_email), 'role', 'authenticated')::text, false); execute 'set role authenticated'; end $$;
create or replace function pg_temp.ok(p_nome text, p_cond boolean) returns text language sql as $$
  select case when p_cond then 'OK     ' else 'FALHOU ' end || p_nome $$;
create or replace function pg_temp.erro(p_sql text) returns text language plpgsql as $$
begin execute p_sql; return 'sem erro'; exception when others then return 'erro esperado: ' || sqlerrm; end $$;
grant execute on function pg_temp.ok(text, boolean), pg_temp.erro(text) to authenticated;

\echo == 1. Estados e municípios
select pg_temp.ok('27 estados', (select count(*) from uf) = 27);
select pg_temp.ok('municípios do Brasil com coordenada', (select count(*) from municipio) > 5500 and (select count(*) from municipio where latitude is null) = 0);
select pg_temp.ok('PE continua com 185', (select count(*) from municipio where uf = 'PE') = 185);
select pg_temp.ok('nome repetido em estados diferentes', (select count(*) from municipio where nome = 'Bom Jesus') > 1);
select pg_temp.ok('distância Recife–Caruaru ~ 120 km', (select distancia_km(2611606, 2604106)) between 110 and 130);
select pg_temp.ok('distância no mesmo município = 0', distancia_km(2611606, 2611606) = 0);

\echo == 2. Município pelo endereço
select pg_temp.ok('Recife-PE', municipio_do_endereco('Rua X, 12, Boa Viagem, Recife-PE') = 2611606);
select pg_temp.ok('bairro com nome de cidade: vale a última', municipio_do_endereco('Rua Olinda, 5, Casa Amarela, Recife') = 2611606);
select pg_temp.ok('outro estado pela sigla', municipio_do_endereco('rua y, cruz das almas, maceio, al') = 2704302);
select pg_temp.ok('CEP depois da sigla', municipio_do_endereco('Rua A, Juazeiro do Norte- CE 63016055') = 2307304);
select pg_temp.ok('forma curta (Jaboatão)', municipio_do_endereco('Av Z, 30, Piedade, Jaboatao') = 2607901);
select pg_temp.ok('sem cidade: vazio', municipio_do_endereco('loteamento santa barbara, n 80') is null);

\echo == 3. Cadastro e permissões
create temp table t as select
  (select m.id from militar m join ome o on o.id = m.ome_id where o.sigla = '1ºGB' and m.situacao = 'ATIVO' order by m.matricula limit 1) m1,
  (select m.id from militar m join ome o on o.id = m.ome_id where o.sigla = '5ºGB' and m.situacao = 'ATIVO' order by m.matricula limit 1) m5;
grant select on t to authenticated;
update ome set municipio_ibge = 2611606 where sigla = '1ºGB';
update militar set secao_id = null, endereco = 'Rua A, 1, Centro, Caruaru-PE', municipio_residencia = null where id = (select m1 from t);
select pg_temp.ok('pendência quando falta o município', (select 'Município de residência' = any (pendencias) from v_militar where id = (select m1 from t)));
select pg_temp.como('gestor1gb@test');
update militar set municipio_residencia = 2604106 where id = (select m1 from t);
select pg_temp.ok('OME grava o município de residência', (select municipio_residencia from militar where id = (select m1 from t)) = 2604106);
select pg_temp.ok('view: nome, estado, distância e mesmo município', (select residencia_municipio = 'Caruaru' and residencia_uf = 'PE' and distancia_km between 110 and 130 and not mesmo_municipio
  from v_militar where id = (select m1 from t)));
select pg_temp.ok('sem pendência de município', (select not ('Município de residência' = any (pendencias)) from v_militar where id = (select m1 from t)));
select pg_temp.erro($$update militar set municipio_residencia = 9999999 where id = (select m1 from t)$$) as "município inexistente";
select pg_temp.ok('OME não altera militar de outra OME (0 linhas)', (select pg_temp.erro($$update militar set municipio_residencia = 2611606 where id = (select m5 from t)$$)) = 'sem erro');
reset role; select set_config('request.jwt.claims', '', false) \g /dev/null
select pg_temp.ok('... e o de outra OME não mudou', (select municipio_residencia is distinct from 2611606 from militar where id = (select m5 from t)));
select pg_temp.como('gestor1gb@test');
select aplicar_lote((select ome_id from militar where id = (select m1 from t)),
  jsonb_build_array(jsonb_build_object('id', (select m1 from t), 'municipio_residencia', '2611606')), '[]'::jsonb, '[]'::jsonb, null) \g /dev/null
select pg_temp.ok('planilha da OME grava o município (aplicar_lote)', (select mesmo_municipio from v_militar where id = (select m1 from t)));
reset role; select set_config('request.jwt.claims', '', false) \g /dev/null

rollback;
