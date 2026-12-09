import { useState, useEffect, useCallback } from 'react'
import { useNavigate } from 'react-router-dom'
import { supabase } from '../lib/supabase'
import { buscarTodos } from '../lib/paginar'
import { useAuth } from '../contexts/AuthContext'
import { logErro } from '../lib/erros'
import { C, F, card, inputCss, thStyle, tdStyle, pill } from '../lib/ds'
import { boletoQuitado, semAcentoUp, PC_STATUS_OPTS, rotuloCrediarioDevedor } from '../lib/indicadores'

const fBRL = v => (Number(v) || 0).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })
const fData = iso => iso ? String(iso).slice(0, 10).split('-').reverse().join('/') : ''
function hojeISO() {
  const d = new Date()
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`
}
function somarDias(iso, n) {
  const d = new Date(iso + 'T12:00:00'); d.setDate(d.getDate() + n)
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`
}
const SEM_STATUS = '(sem status)'
const corStatus = s => s === 'Processo concluído' ? 'success'
  : s === 'Aguardando a audiência' ? 'warning'
  : s === 'Encaminhar documentos' ? 'danger'
  : s === SEM_STATUS ? 'default' : 'info'

export default function PequenasCausas() {
  const { isAdmin, profile } = useAuth()
  const navigate = useNavigate()
  const [devedores, setDevedores] = useState([])
  const [filiais, setFiliais] = useState([])
  const [carregando, setCarregando] = useState(true)
  const [erro, setErro] = useState('')
  const [busca, setBusca] = useState('')
  const [status, setStatus] = useState('')
  const [filtroFilial, setFiltroFilial] = useState('')

  useEffect(() => {
    supabase.from('filiais').select('id, nome').order('nome').then(({ data }) => setFiliais(data || []))
  }, [])

  const carregar = useCallback(async () => {
    setCarregando(true)
    const { data, error } = await buscarTodos(() => {
      let q = supabase.from('cobrancas_devedores')
        .select(`id, nome_pagador, pagador, telefone, filial_id, status_cobranca, ultima_atualizacao,
          status_pequenas_causas, data_audiencia, situacao_audiencia,
          cobrancas_boletos ( valor, data_vencimento, data_liquidacao, situacao_atual, situacao_boleto, nosso_numero )`)
        .eq('pequenas_causas', true)
      if (filtroFilial) q = q.eq('filial_id', filtroFilial)
      else if (!isAdmin && profile?.filial_id) q = q.eq('filial_id', profile.filial_id)
      return q
    }, { ordenarPorId: true })
    if (error) { logErro('Pequenas causas', error); setErro(error.message) } else setErro('')
    setDevedores(data || [])
    setCarregando(false)
  }, [filtroFilial, isAdmin, profile?.filial_id])
  useEffect(() => { carregar() }, [carregar])

  const hoje = hojeISO()
  const em7 = somarDias(hoje, 7)
  const linhas = devedores.map(d => {
    const abertos = (d.cobrancas_boletos || []).filter(b => !boletoQuitado(b))
    const vencidos = abertos.filter(b => b.data_vencimento && String(b.data_vencimento).slice(0, 10) < hoje)
    return {
      ...d,
      st: d.status_pequenas_causas || SEM_STATUS,
      aberto: abertos.reduce((s, b) => s + (Number(b.valor) || 0), 0),
      qtdVencidos: vencidos.length,
    }
  })

  const contagem = Object.fromEntries([...PC_STATUS_OPTS, SEM_STATUS].map(s => [s, 0]))
  linhas.forEach(l => { contagem[l.st] = (contagem[l.st] || 0) + 1 })
  const opcoesStatus = Object.keys(contagem).filter(s => contagem[s] > 0 || PC_STATUS_OPTS.includes(s))

  const termo = semAcentoUp(busca.trim())
  const visiveis = linhas
    .filter(l => !status || l.st === status)
    .filter(l => !termo || semAcentoUp(`${l.nome_pagador} ${l.pagador || ''}`).includes(termo))
    .sort((a, b) => {
      // Próximas audiências primeiro; depois as sem data; por fim as já passadas.
      const ga = !a.data_audiencia ? 1 : a.data_audiencia >= hoje ? 0 : 2
      const gb = !b.data_audiencia ? 1 : b.data_audiencia >= hoje ? 0 : 2
      if (ga !== gb) return ga - gb
      if (ga === 0) return a.data_audiencia.localeCompare(b.data_audiencia)
      if (ga === 2) return b.data_audiencia.localeCompare(a.data_audiencia)
      return (a.nome_pagador || '').localeCompare(b.nome_pagador || '')
    })

  const totalAberto = linhas.reduce((s, l) => s + l.aberto, 0)
  const proximas = linhas.filter(l => l.data_audiencia && l.data_audiencia >= hoje && l.data_audiencia <= em7).length
  const futuras = linhas.filter(l => l.data_audiencia && l.data_audiencia >= hoje).length
  const filialMap = Object.fromEntries(filiais.map(f => [f.id, f.nome]))
  const mostrarFilial = isAdmin && filiais.length > 1

  const chip = (valor, rotulo, qtd) => {
    const ativo = status === valor
    return (
      <button key={valor || 'todos'} type="button" onClick={() => setStatus(valor)} aria-pressed={ativo}
        style={{
          padding: '0.38rem 0.8rem', borderRadius: '999px', cursor: 'pointer', fontFamily: F.body, fontSize: '0.8rem',
          fontWeight: ativo ? '700' : '500', whiteSpace: 'nowrap',
          border: `1.5px solid ${ativo ? C.primaryContainer : C.borderSubtle}`,
          background: ativo ? C.primaryContainer : C.surfaceContainerLowest,
          color: ativo ? C.onPrimary : C.onSurfaceVariant,
        }}>
        {rotulo} <span style={{ opacity: 0.8, fontVariantNumeric: 'tabular-nums' }}>({qtd})</span>
      </button>
    )
  }

  const Resumo = ({ rotulo, valor, detalhe, cor }) => (
    <div style={{ ...card, padding: '1rem 1.1rem' }}>
      <div style={{ fontFamily: F.body, fontSize: '0.72rem', fontWeight: '700', color: C.onSurfaceVariant, textTransform: 'uppercase', letterSpacing: '0.5px' }}>{rotulo}</div>
      <div style={{ fontFamily: F.headline, fontSize: '1.35rem', fontWeight: '800', color: cor || C.onSurface, marginTop: '0.2rem', fontVariantNumeric: 'tabular-nums' }}>{valor}</div>
      {detalhe && <div style={{ fontFamily: F.body, fontSize: '0.78rem', color: C.onSurfaceVariant, marginTop: '0.15rem' }}>{detalhe}</div>}
    </div>
  )

  return (
    <div className="pg">
      <div style={{ display: 'flex', alignItems: 'flex-start', justifyContent: 'space-between', flexWrap: 'wrap', gap: '0.75rem', marginBottom: '1.25rem' }}>
        <div>
          <h1 style={{ fontSize: '1.4rem', fontWeight: '800', fontFamily: F.headline, color: C.onSurface, margin: '0 0 0.25rem', letterSpacing: '-0.3px' }}>
            Pequenas Causas
          </h1>
          <p style={{ color: C.onSurfaceVariant, fontFamily: F.body, margin: 0, fontSize: '0.85rem' }}>
            Clientes marcados com “⚖️ Pequenas causas” na Cobrança. Clique no cliente para abrir a ficha completa.
          </p>
        </div>
        {mostrarFilial && (
          <select value={filtroFilial} onChange={e => setFiltroFilial(e.target.value)}
            style={{ ...inputCss, width: 'auto', minWidth: '170px' }}>
            <option value="">Todas as filiais</option>
            {filiais.map(f => <option key={f.id} value={f.id}>{f.nome}</option>)}
          </select>
        )}
      </div>

      {erro && (
        <div style={{ background: C.statusDangerBg, color: C.statusDanger, borderRadius: '0.5rem', padding: '0.75rem 1rem', fontFamily: F.body, fontSize: '0.85rem', marginBottom: '1rem' }}>
          Não foi possível carregar: {erro}
        </div>
      )}

      <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(min(100%, 200px), 1fr))', gap: '1rem', marginBottom: '1.25rem' }}>
        <Resumo rotulo="Clientes" valor={carregando ? '…' : linhas.length} detalhe="em pequenas causas" />
        <Resumo rotulo="Valor em aberto" valor={carregando ? '…' : fBRL(totalAberto)} detalhe="boletos não quitados" cor={C.statusDanger} />
        <Resumo rotulo="Audiências marcadas" valor={carregando ? '…' : futuras}
          detalhe={proximas ? `${proximas} nos próximos 7 dias` : 'nenhuma nos próximos 7 dias'}
          cor={proximas ? C.statusWarning : undefined} />
      </div>

      <div style={{ ...card, padding: '1rem' }}>
        <div style={{ display: 'flex', flexWrap: 'wrap', gap: '0.75rem', alignItems: 'center', marginBottom: '0.9rem' }}>
          <input value={busca} onChange={e => setBusca(e.target.value)} placeholder="Buscar cliente pelo nome…"
            aria-label="Buscar cliente" style={{ ...inputCss, flex: '1 1 240px', maxWidth: '360px' }} />
          <div style={{ display: 'flex', flexWrap: 'wrap', gap: '0.4rem' }}>
            {chip('', 'Todos', linhas.length)}
            {opcoesStatus.map(s => chip(s, s, contagem[s]))}
          </div>
        </div>

        {carregando ? (
          <p style={{ fontFamily: F.body, color: C.onSurfaceVariant, margin: 0 }}>Carregando…</p>
        ) : visiveis.length === 0 ? (
          <p style={{ fontFamily: F.body, color: C.onSurfaceVariant, margin: 0 }}>
            {linhas.length ? 'Nenhum cliente com estes filtros.' : 'Nenhum cliente marcado com pequenas causas.'}
          </p>
        ) : (
          <div style={{ overflowX: 'auto' }}>
            <table style={{ width: '100%', borderCollapse: 'collapse', fontVariantNumeric: 'tabular-nums' }}>
              <thead>
                <tr>
                  {['Cliente', 'Telefone', 'Status', 'Audiência', 'Em aberto', ...(mostrarFilial ? ['Filial'] : []), 'Atualizado'].map(h => (
                    <th key={h} style={{ ...thStyle, textAlign: h === 'Em aberto' ? 'right' : 'left' }}>{h}</th>
                  ))}
                </tr>
              </thead>
              <tbody>
                {visiveis.map(l => {
                  const proxima = l.data_audiencia && l.data_audiencia >= hoje && l.data_audiencia <= em7
                  const passada = l.data_audiencia && l.data_audiencia < hoje
                  return (
                    <tr key={l.id} onClick={() => navigate('/cobrancas', { state: { abrirDevedor: l.id } })}
                      title="Abrir a ficha na Cobrança" style={{ cursor: 'pointer' }}
                      onMouseEnter={e => e.currentTarget.style.background = C.surfaceContainerLow}
                      onMouseLeave={e => e.currentTarget.style.background = 'transparent'}>
                      <td style={tdStyle}>
                        <div style={{ fontWeight: '700' }}>
                          {l.nome_pagador}
                          {rotuloCrediarioDevedor(l.cobrancas_boletos) && <span style={{ fontWeight: '500', color: C.onSurfaceVariant, fontSize: '0.85em' }}> ({rotuloCrediarioDevedor(l.cobrancas_boletos)})</span>}
                        </div>
                        {l.pagador && semAcentoUp(l.pagador) !== semAcentoUp(l.nome_pagador) && (
                          <div style={{ fontSize: '0.75rem', color: C.onSurfaceVariant }}>Pagador: {l.pagador}</div>
                        )}
                      </td>
                      <td style={{ ...tdStyle, whiteSpace: 'nowrap' }}>
                        {l.telefone
                          ? <a href={`tel:${l.telefone.replace(/\D/g, '')}`} onClick={e => e.stopPropagation()} style={{ color: C.secondary, textDecoration: 'none' }}>{l.telefone}</a>
                          : <span style={{ color: C.onSurfaceVariant }}>—</span>}
                      </td>
                      <td style={tdStyle}><span style={pill(corStatus(l.st))}>{l.st === SEM_STATUS ? 'Sem status' : l.st}</span></td>
                      <td style={{ ...tdStyle, whiteSpace: 'nowrap' }}>
                        {l.data_audiencia ? (
                          <>
                            <span style={{ fontWeight: '700', color: proxima ? C.statusWarning : passada ? C.onSurfaceVariant : C.onSurface }}>
                              {fData(l.data_audiencia)}{l.data_audiencia === hoje ? ' · hoje' : proxima ? ' · em breve' : ''}
                            </span>
                            {l.situacao_audiencia && <div style={{ fontSize: '0.75rem', color: C.onSurfaceVariant, whiteSpace: 'normal' }}>{l.situacao_audiencia}</div>}
                          </>
                        ) : <span style={{ color: C.onSurfaceVariant }}>—</span>}
                      </td>
                      <td style={{ ...tdStyle, textAlign: 'right', whiteSpace: 'nowrap' }}>
                        <div style={{ fontWeight: '700', color: l.aberto > 0 ? C.statusDanger : C.statusSuccess }}>{l.aberto > 0 ? fBRL(l.aberto) : 'Quitado'}</div>
                        {l.qtdVencidos > 0 && <div style={{ fontSize: '0.75rem', color: C.onSurfaceVariant }}>{l.qtdVencidos} vencido{l.qtdVencidos !== 1 ? 's' : ''}</div>}
                      </td>
                      {mostrarFilial && <td style={{ ...tdStyle, color: C.onSurfaceVariant }}>{filialMap[l.filial_id] || '—'}</td>}
                      <td style={{ ...tdStyle, whiteSpace: 'nowrap', color: C.onSurfaceVariant }}>{fData(l.ultima_atualizacao)}</td>
                    </tr>
                  )
                })}
              </tbody>
            </table>
          </div>
        )}
      </div>
    </div>
  )
}
