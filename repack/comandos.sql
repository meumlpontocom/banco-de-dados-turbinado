-- Laboratório: REPACK, a novidade do PostgreSQL 19 que encolhe a tabela sem travar o app
-- Canal Banco de Dados Turbinado (YouTube)
--
-- Comandos do vídeo, na ordem em que aparecem. Rode no psql (PostgreSQL 19).
-- Como subir o Postgres com Docker: veja o README.md na raiz do repositório.
-- Os tempos variam com a máquina; no vídeo, cada modo foi medido 3 vezes
-- (vale a mediana), sempre numa tabela recriada e inchada do zero.
--
-- O "APP": em outro terminal, o pgbench com 4 clientes lendo e atualizando
-- pedidos (o script está em repack/carga.pgbench). Na pasta do repositório:
--
--   docker exec -i pg-lab sh -c 'cat > /tmp/carga.pgbench' < repack/carga.pgbench
--   docker exec pg-lab pgbench -n -U postgres -c 4 -j 4 -T 120 -P 1 -f /tmp/carga.pgbench postgres
--
-- O -P 1 mostra as transações por segundo a cada segundo: é o "monitor" do vídeo.
-- Deixe ele rodando enquanto executa o VACUUM FULL, o REPACK e o REPACK (CONCURRENTLY).

-- Mostra quanto tempo cada comando levou (comando do psql)
\timing on

-- Recomeçar do zero, se você já rodou antes
DROP TABLE IF EXISTS pedidos;
DROP TABLE IF EXISTS eventos;

-- 1. A tabela de pedidos (a mesma dos laboratórios anteriores)
CREATE TABLE pedidos (
  id         bigint        NOT NULL,
  cliente_id int           NOT NULL,
  valor      numeric(10,2) NOT NULL,
  status     text          NOT NULL,
  criado_em  timestamptz   NOT NULL
);

-- 20 milhões de pedidos; setseed fixa a semente do random(): os dados saem iguais aos do vídeo
SELECT setseed(0.42) \gset
INSERT INTO pedidos
SELECT g,
       1 + floor(random() * 800000)::int,
       round((10 + random() * 900)::numeric, 2),
       (ARRAY['pago','enviado','entregue'])[1 + floor(random() * 3)::int],
       timestamptz '2024-01-01 00:00:00+00' + g * interval '3 seconds'
  FROM generate_series(1, 20000000) AS g;

ALTER TABLE pedidos ADD PRIMARY KEY (id);
VACUUM (ANALYZE) pedidos;

-- Tamanho: tabela + índice
SELECT pg_size_pretty(pg_table_size('pedidos')) AS tabela,
       pg_size_pretty(pg_indexes_size('pedidos')) AS indice,
       pg_size_pretty(pg_total_relation_size('pedidos')) AS total,
       pg_total_relation_size('pedidos') AS total_bytes;

-- 2. A migration: guardar o valor em centavos (UPDATE em todas as linhas)
ALTER TABLE pedidos ADD COLUMN valor_centavos bigint;
UPDATE pedidos SET valor_centavos = valor * 100;

-- O VACUUM limpa as versões mortas, mas não devolve o espaço para o disco
VACUUM (ANALYZE) pedidos;

SELECT pg_size_pretty(pg_table_size('pedidos')) AS tabela,
       pg_size_pretty(pg_indexes_size('pedidos')) AS indice,
       pg_size_pretty(pg_total_relation_size('pedidos')) AS total,
       pg_total_relation_size('pedidos') AS total_bytes;

-- 3. O jeito antigo, com o app rodando: o app para enquanto o comando roda
VACUUM FULL pedidos;

SELECT pg_size_pretty(pg_table_size('pedidos')) AS tabela,
       pg_size_pretty(pg_indexes_size('pedidos')) AS indice,
       pg_size_pretty(pg_total_relation_size('pedidos')) AS total,
       pg_total_relation_size('pedidos') AS total_bytes;

-- Inchar de novo para o próximo teste: o mesmo UPDATE grava outra versão de cada linha
UPDATE pedidos SET valor_centavos = valor * 100;
VACUUM pedidos;

-- 4. REPACK sem opção (novo no 19): mesmo lock do VACUUM FULL, o app para de novo
REPACK pedidos;

SELECT pg_size_pretty(pg_total_relation_size('pedidos')) AS total;

UPDATE pedidos SET valor_centavos = valor * 100;
VACUUM pedidos;

-- 5. REPACK (CONCURRENTLY): o app fica mais lento, mas não trava
REPACK (CONCURRENTLY) pedidos;

SELECT pg_size_pretty(pg_total_relation_size('pedidos')) AS total;

-- Para acompanhar o progresso, rode em OUTRA sessão do psql enquanto o REPACK roda:
-- SELECT phase, heap_blks_total, heap_blks_scanned, heap_tuples_updated
--   FROM pg_stat_progress_repack;

-- Exemplo (não executado no vídeo): o antigo CLUSTER agora se escreve REPACK USING INDEX
-- REPACK pedidos USING INDEX pedidos_pkey;

-- 6. Pegadinha: tabela sem chave primária
-- Este comando dá ERRO de propósito
CREATE TABLE eventos (id bigint, tipo text, criado_em timestamptz);
INSERT INTO eventos SELECT g, 'clique', now() FROM generate_series(1, 1000) AS g;
REPACK (CONCURRENTLY) eventos;

-- Para resolver (exemplo, não executado no vídeo): crie a chave primária antes
-- ALTER TABLE eventos ADD PRIMARY KEY (id);

-- O CONCURRENTLY também recusa tabela particionada e tabela UNLOGGED.

-- 7. Pegadinha: dentro de uma transação
-- Este comando dá ERRO de propósito
BEGIN;
REPACK (CONCURRENTLY) pedidos;
ROLLBACK;

-- 8. Pegadinha: snapshot tirado antes do REPACK vê a tabela vazia
-- Só em REPEATABLE READ (ou SERIALIZABLE): no padrão, READ COMMITTED, cada comando enxerga o banco de novo
-- O \! roda o REPACK em outra sessão, no meio desta transação
BEGIN ISOLATION LEVEL REPEATABLE READ;
SELECT now() AS inicio_do_relatorio;
\! psql -X -q -U postgres -c "REPACK (CONCURRENTLY) pedidos"
SELECT count(*) AS pedidos FROM pedidos;
COMMIT;
SELECT count(*) AS pedidos FROM pedidos;

-- 9. Pegadinha: relatório com transação aberta que já leu a tabela
-- Com o app rodando: o relatório abre em outra sessão (em segundo plano), lê os pedidos
-- e segura a transação por 15 s; o REPACK termina a cópia e espera o relatório para
-- trocar os arquivos, e o app espera na fila atrás dele. Olhe o pgbench parar.
\! sh -c 'psql -X -q -U postgres -c "BEGIN" -c "SELECT count(*) FROM pedidos" -c "SELECT pg_sleep(15)" -c "COMMIT" > /dev/null &'
SELECT pg_sleep(1);
REPACK (CONCURRENTLY) pedidos;

-- Antes de rodar o REPACK, procure transação longa aberta:
SELECT pid, now() - xact_start AS aberta_ha, state, left(query, 60) AS consulta
  FROM pg_stat_activity
 WHERE xact_start IS NOT NULL AND pid <> pg_backend_pid()
 ORDER BY xact_start;
