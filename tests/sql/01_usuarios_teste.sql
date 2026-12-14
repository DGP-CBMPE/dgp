-- usuários de teste (senha: Senha12345)
insert into auth.users (email, encrypted_password, raw_user_meta_data) values
 ('admin@dgp.test', md5('Senha12345'), '{"nome":"ADMIN TESTE"}'), ('dgp@test', md5('Senha12345'), '{"nome":"1ºTen QOC OPERADOR DGP"}'),
 ('gestor1gb@test', md5('Senha12345'), '{"nome":"GESTOR 1ºGB"}'), ('leitor1gb@test', md5('Senha12345'), '{"nome":"LEITOR 1ºGB"}'),
 ('comando@test', md5('Senha12345'), '{"nome":"LEITOR GERAL"}'), ('gestor5gb@test', md5('Senha12345'), '{"nome":"GESTOR 5ºGB"}')
on conflict (email) do nothing;
update perfil set papel = (case email when 'admin@dgp.test' then 'ADMIN' when 'dgp@test' then 'DGP' when 'comando@test' then 'LEITOR_GERAL'
  when 'leitor1gb@test' then 'LEITOR' else 'GESTOR' end)::papel_usuario, pode_ver_saude = email in ('admin@dgp.test','dgp@test'), ativo = true, deve_trocar_senha = false where email like '%test%';
insert into perfil_ome (perfil_id, ome_id)
select p.id, o.id from perfil p join ome o on o.sigla = case p.email when 'gestor1gb@test' then '1ºGB' when 'leitor1gb@test' then '1ºGB' when 'gestor5gb@test' then '5ºGB' end
on conflict do nothing;
