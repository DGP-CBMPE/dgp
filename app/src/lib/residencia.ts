// Residência do militar (versão 1.8.1): município do IBGE (todo o Brasil); o estado vem do município.
import { supabase } from './supabase';
import { useConsulta } from './consulta';
import { buscarTodos, semAcento } from './util';

export type Mun = { codigo: number; nome: string; uf: string };

export const UFS: [string, string][] = [
  ['AC', 'Acre'], ['AL', 'Alagoas'], ['AP', 'Amapá'], ['AM', 'Amazonas'], ['BA', 'Bahia'], ['CE', 'Ceará'], ['DF', 'Distrito Federal'],
  ['ES', 'Espírito Santo'], ['GO', 'Goiás'], ['MA', 'Maranhão'], ['MT', 'Mato Grosso'], ['MS', 'Mato Grosso do Sul'], ['MG', 'Minas Gerais'],
  ['PA', 'Pará'], ['PB', 'Paraíba'], ['PR', 'Paraná'], ['PE', 'Pernambuco'], ['PI', 'Piauí'], ['RJ', 'Rio de Janeiro'],
  ['RN', 'Rio Grande do Norte'], ['RS', 'Rio Grande do Sul'], ['RO', 'Rondônia'], ['RR', 'Roraima'], ['SC', 'Santa Catarina'],
  ['SP', 'São Paulo'], ['SE', 'Sergipe'], ['TO', 'Tocantins'],
];

/** Todos os municípios (≈ 5.570), carregados uma vez por sessão */
export function useMunicipios() {
  return useConsulta('municipios:todos', () => buscarTodos<Mun>(() => supabase.from('municipio').select('codigo,nome,uf').order('codigo')), 3_600_000);
}

export const rotuloResidencia = (r: any) => (r?.residencia_municipio ? `${r.residencia_municipio}/${r.residencia_uf}` : '');

/** "Recife/PE", "Maceió - AL", "Caruaru" (sem estado = PE; se não houver em PE, nome único no Brasil) */
export function acharMunicipio(lista: Mun[], texto: string): Mun | null {
  const t = semAcento(texto || '').replace(/\s+/g, ' ').trim();
  if (!t) return null;
  const porNome = (nome: string) => lista.filter((x) => semAcento(x.nome) === nome);
  const inteiro = porNome(t);
  if (inteiro.length) return inteiro.find((x) => x.uf === 'PE') || (inteiro.length === 1 ? inteiro[0] : null);
  const m = t.match(/^(.*\S)\s*(?:[/,-]\s*|\s)\(?([a-z]{2})\)?\.?$/);
  if (!m || !UFS.some(([u]) => u.toLowerCase() === m[2])) return null;
  return porNome(m[1].replace(/[\s/,-]+$/, '').trim()).find((x) => x.uf === m[2].toUpperCase()) || null;
}

export const textoDistancia = (r: any) =>
  r?.mesmo_municipio ? 'mora no município de trabalho'
    : r?.distancia_km != null ? `mora a ${Number(r.distancia_km).toLocaleString('pt-BR')} km do município de trabalho (em linha reta)` : '';
