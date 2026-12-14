-- Laboratório: OFFSET lento x paginação pela chave
-- Canal Banco de Dados Turbinado (YouTube)
--
-- Comandos do vídeo, na ordem em que aparecem. Rode no psql (PostgreSQL 19).
-- Como subir o Postgres com Docker: veja o README.md na raiz do repositório.
-- Os tempos variam com a máquina; no vídeo, cada consulta foi medida 5 vezes
-- (vale a mediana), depois de uma execução de aquecimento.

-- Mostra quanto tempo cada comando levou (comando do psql)
\timing on

-- Recomeçar do zero, se você já rodou antes
DROP TABLE IF EXISTS pedidos;

-- 1. Criar a tabela
CREATE TABLE pedidos (
  id         bigint        NOT NULL,
  cliente_id int           NOT NULL,
  valor      numeric(10,2) NOT NULL,
  status     text          NOT NULL,
  criado_em  timestamptz   NOT NULL
);

-- 2. Encher com 20 milhões de pedidos
-- setseed fixa a semente do random(): os dados saem iguais aos do vídeo
SELECT setseed(0.42) \gset
INSERT INTO pedidos
SELECT g,
       1 + floor(random() * 800000)::int,
       round((10 + random() * 900)::numeric, 2),
       (ARRAY['pago','enviado','entregue'])[1 + floor(random() * 3)::int],
       timestamptz '2024-01-01 00:00:00+00' + g * interval '3 seconds'
  FROM generate_series(1, 20000000) AS g;

-- Estatísticas para o planner
VACUUM (ANALYZE) pedidos;

-- 3. Chave primária (cria o índice B-tree em id)
ALTER TABLE pedidos ADD PRIMARY KEY (id);

SELECT count(*) FROM pedidos;

-- 4. Medir o OFFSET: página 1, página 500 mil e última página
SELECT * FROM pedidos ORDER BY id LIMIT 20 OFFSET 0;
SELECT * FROM pedidos ORDER BY id LIMIT 20 OFFSET 9999980;
SELECT * FROM pedidos ORDER BY id LIMIT 20 OFFSET 19999980;

-- 5. Corrigir: paginação pela chave
-- O app guarda o último id da página anterior e pede os 20 seguintes
SELECT * FROM pedidos WHERE id > 19999980 ORDER BY id LIMIT 20;

-- 6. EXPLAIN das duas: quantas linhas e páginas cada uma percorre
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF, TIMING OFF)
SELECT * FROM pedidos ORDER BY id LIMIT 20 OFFSET 19999980;

EXPLAIN (ANALYZE, BUFFERS, COSTS OFF, TIMING OFF)
SELECT * FROM pedidos WHERE id > 19999980 ORDER BY id LIMIT 20;

-- Tamanho da tabela e do índice
SELECT pg_size_pretty(pg_relation_size('pedidos')) AS tabela,
       pg_size_pretty(pg_relation_size('pedidos_pkey')) AS indice,
       current_setting('shared_buffers') AS shared_buffers;
