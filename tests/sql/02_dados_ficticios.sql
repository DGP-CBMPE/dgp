-- Dados fictícios para testes (nomes gerados; nenhuma pessoa real)
insert into termo_aceite (perfil_id, versao) select p.id, t.versao from perfil p cross join (select max(versao) versao from termo_uso) t on conflict do nothing;
create temp table nm(i int, n text); insert into nm select row_number() over (), x from unnest(array['ANA','BRUNO','CARLA','DIEGO','EDUARDA','FELIPE','GABRIELA','HUGO','ISABELA','JOAO','KARINA','LUCAS','MARIANA','NATAN','OTAVIO','PAULA','RAFAEL','SABRINA','TIAGO','VANESSA']) x;
create temp table sn(i int, n text); insert into sn select row_number() over (), x from unnest(array['ALMEIDA','BARBOSA','CAVALCANTI','DUARTE','FERREIRA','GOMES','LIMA','MEDEIROS','NASCIMENTO','OLIVEIRA','PEREIRA','RIBEIRO','SANTOS','TAVARES','VASCONCELOS']) x;
insert into secao (ome_id, nome, ordem) select o.id, s, k from ome o, unnest(array['Comando','1ª SBI','2ª SBI','SAP']) with ordinality t(s,k) where o.sigla='1ºGB';
insert into militar (matricula, nome, nome_guerra, posto_id, ome_id, secao_id, atividade, ano_ingresso, sexo, ordem_antiguidade, numero_funcional)
select lpad((900000+o.id*100+g)::text,6,'0')||'-0',
  (select n from nm where i=1+(o.id*7+g)%20)||' '||(select n from sn where i=1+(g*3+o.id)%15)||' '||(select n from sn where i=1+(g*5+o.id*2)%15),
  (select n from sn where i=1+(g*5+o.id*2)%15),
  (select id from posto_graduacao order by ordem desc limit 1 offset (g%7)), o.id,
  case when o.sigla='1ºGB' then (select id from secao where ome_id=o.id order by ordem limit 1 offset (g%4)) end,
  (case when g%4=0 then 'ADMINISTRATIVO' else 'OPERACIONAL' end)::atividade_tipo, 2002+(g%20), case when g%4=0 then 'F' else 'M' end, g,
  case when g%10<>0 then (2400000+o.id*100+g)::text||'/0'||(1+g%2) end
from ome o cross join generate_series(1, case when (select sigla from ome where id=o.id)='1ºGB' then 30 else 6 end) g;
update militar set matricula = left(matricula,6)||'-'||(select case when 11-(s%11)>=10 then 0 else 11-(s%11) end from (select sum(substr(matricula,i,1)::int*(8-i)) s from generate_series(1,6) i) x);
