-- Laboratório: DELETE não libera disco, particionamento resolve
-- Canal Banco de Dados Turbinado (YouTube)
--
-- Comandos do vídeo, na ordem em que aparecem. Rode no psql (PostgreSQL 19).
-- Como subir o Postgres com Docker: veja o README.md na raiz do repositório.
--
-- Os números do seu teste vão diferir dos do vídeo. Os tempos dependem da
-- máquina, e no vídeo os relatórios e os EXPLAIN foram medidos antes do
-- DELETE e do DROP. Seguindo a ordem deste arquivo, você os roda depois.

-- Mostra quanto tempo cada comando levou (comando do psql)
\timing on

-- Recomeçar do zero, se você já rodou antes
DROP TABLE IF EXISTS pedidos;
DROP TABLE IF EXISTS pedidos_part;

-- 0. Preparação: a tabela comum, com 20 milhões de pedidos (jan/2024 a nov/2025)
-- setseed fixa a semente do random(): os dados saem iguais aos do vídeo
CREATE TABLE pedidos (
  id         bigint        NOT NULL,
  cliente_id int           NOT NULL,
  valor      numeric(10,2) NOT NULL,
  status     text          NOT NULL,
  criado_em  timestamptz   NOT NULL
);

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

-- 1. Quanto a tabela ocupa no disco
SELECT pg_size_pretty(pg_table_size('pedidos')) AS tabela, pg_size_pretty(pg_indexes_size('pedidos')) AS indice,
       pg_size_pretty(pg_total_relation_size('pedidos')) AS total, pg_total_relation_size('pedidos') AS total_bytes;

-- 2. A missão: apagar os pedidos de 2024
SELECT count(*) AS pedidos_de_2024 FROM pedidos WHERE criado_em < '2025-01-01';

DELETE FROM pedidos WHERE criado_em < '2025-01-01';

-- O tamanho não muda
SELECT pg_size_pretty(pg_table_size('pedidos')) AS tabela, pg_size_pretty(pg_indexes_size('pedidos')) AS indice,
       pg_size_pretty(pg_total_relation_size('pedidos')) AS total, pg_total_relation_size('pedidos') AS total_bytes;

-- 3. VACUUM: libera o espaço para reúso, mas o arquivo continua do mesmo tamanho
VACUUM pedidos;

SELECT pg_size_pretty(pg_table_size('pedidos')) AS tabela, pg_size_pretty(pg_indexes_size('pedidos')) AS indice,
       pg_size_pretty(pg_total_relation_size('pedidos')) AS total, pg_total_relation_size('pedidos') AS total_bytes;

-- 4. REPACK (no PostgreSQL 19, substitui o VACUUM FULL): reescreve a tabela e
-- devolve o espaço, mas trava a tabela enquanto roda
REPACK pedidos;

SELECT pg_size_pretty(pg_table_size('pedidos')) AS tabela, pg_size_pretty(pg_indexes_size('pedidos')) AS indice,
       pg_size_pretty(pg_total_relation_size('pedidos')) AS total, pg_total_relation_size('pedidos') AS total_bytes;

-- 5. Particionar por mês
-- Este comando dá ERRO de propósito: a chave primária precisa incluir a coluna da partição
CREATE TABLE pedidos_part (
  id         bigint        PRIMARY KEY,
  cliente_id int           NOT NULL,
  valor      numeric(10,2) NOT NULL,
  status     text          NOT NULL,
  criado_em  timestamptz   NOT NULL
) PARTITION BY RANGE (criado_em);

-- O jeito certo
CREATE TABLE pedidos_part (
  id         bigint        NOT NULL,
  cliente_id int           NOT NULL,
  valor      numeric(10,2) NOT NULL,
  status     text          NOT NULL,
  criado_em  timestamptz   NOT NULL,
  PRIMARY KEY (id, criado_em)
) PARTITION BY RANGE (criado_em);

-- A primeira partição: janeiro de 2024
CREATE TABLE pedidos_2024_01 PARTITION OF pedidos_part
  FOR VALUES FROM ('2024-01-01') TO ('2024-02-01');

-- As outras 22: a consulta monta os comandos e o \gexec do psql executa cada um
SELECT format('CREATE TABLE pedidos_%s PARTITION OF pedidos_part FOR VALUES FROM (%L) TO (%L)',
              to_char(m, 'YYYY_MM'), m::date, (m + interval '1 month')::date)
  FROM generate_series(timestamp '2024-02-01', '2025-11-01', interval '1 month') AS m \gexec

-- 6. Encher com os mesmos 20 milhões de pedidos
SELECT setseed(0.42) \gset
INSERT INTO pedidos_part
SELECT g,
       1 + floor(random() * 800000)::int,
       round((10 + random() * 900)::numeric, 2),
       (ARRAY['pago','enviado','entregue'])[1 + floor(random() * 3)::int],
       timestamptz '2024-01-01 00:00:00+00' + g * interval '3 seconds'
  FROM generate_series(1, 20000000) AS g;

VACUUM (ANALYZE) pedidos_part;

-- Cada pedido caiu na partição do seu mês
SELECT tableoid::regclass AS particao, count(*) AS pedidos
  FROM pedidos_part GROUP BY 1 ORDER BY 1;

-- Tamanho somando todas as partições
SELECT count(*) AS particoes, pg_size_pretty(sum(pg_table_size(inhrelid))) AS tabela, pg_size_pretty(sum(pg_indexes_size(inhrelid))) AS indices,
       pg_size_pretty(sum(pg_total_relation_size(inhrelid))) AS total, sum(pg_total_relation_size(inhrelid)) AS total_bytes
  FROM pg_inherits WHERE inhparent = 'pedidos_part'::regclass;

-- 7. Apagar 2024 de novo, agora com DROP das 12 partições
DROP TABLE pedidos_2024_01, pedidos_2024_02, pedidos_2024_03, pedidos_2024_04,
           pedidos_2024_05, pedidos_2024_06, pedidos_2024_07, pedidos_2024_08,
           pedidos_2024_09, pedidos_2024_10, pedidos_2024_11, pedidos_2024_12;

SELECT count(*) AS particoes, pg_size_pretty(sum(pg_table_size(inhrelid))) AS tabela, pg_size_pretty(sum(pg_indexes_size(inhrelid))) AS indices,
       pg_size_pretty(sum(pg_total_relation_size(inhrelid))) AS total, sum(pg_total_relation_size(inhrelid)) AS total_bytes
  FROM pg_inherits WHERE inhparent = 'pedidos_part'::regclass;

SELECT count(*) AS pedidos FROM pedidos_part;

-- Exemplo do vídeo (não foi executado): tirar uma partição da tabela sem apagá-la
-- ALTER TABLE pedidos_part
--   DETACH PARTITION pedidos_2025_01;

-- 8. O relatório de outubro de 2025: tabela comum x particionada
SELECT count(*) AS pedidos, sum(valor) AS faturamento
  FROM pedidos
 WHERE criado_em >= '2025-10-01' AND criado_em < '2025-11-01';

SELECT count(*) AS pedidos, sum(valor) AS faturamento
  FROM pedidos_part
 WHERE criado_em >= '2025-10-01' AND criado_em < '2025-11-01';

-- O EXPLAIN de cada um: a comum lê a tabela toda, a particionada só a partição de outubro
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF, TIMING OFF)
SELECT count(*) AS pedidos, sum(valor) AS faturamento
  FROM pedidos
 WHERE criado_em >= '2025-10-01' AND criado_em < '2025-11-01';

EXPLAIN (ANALYZE, BUFFERS, COSTS OFF, TIMING OFF)
SELECT count(*) AS pedidos, sum(valor) AS faturamento
  FROM pedidos_part
 WHERE criado_em >= '2025-10-01' AND criado_em < '2025-11-01';

-- 9. Sendo justo: um índice comum na data também acelera o relatório
CREATE INDEX pedidos_criado_em_idx ON pedidos (criado_em);

SELECT pg_size_pretty(pg_relation_size('pedidos_criado_em_idx')) AS indice_da_data;

SELECT count(*) AS pedidos, sum(valor) AS faturamento
  FROM pedidos
 WHERE criado_em >= '2025-10-01' AND criado_em < '2025-11-01';

EXPLAIN (ANALYZE, BUFFERS, COSTS OFF, TIMING OFF)
SELECT count(*) AS pedidos, sum(valor) AS faturamento
  FROM pedidos
 WHERE criado_em >= '2025-10-01' AND criado_em < '2025-11-01';

-- 10. Pegadinha: buscar só pelo id, sem a data
SELECT * FROM pedidos WHERE id = 12345678;
SELECT * FROM pedidos_part WHERE id = 12345678;

EXPLAIN (ANALYZE, BUFFERS, COSTS OFF, TIMING OFF)
SELECT * FROM pedidos WHERE id = 12345678;

-- Sem a data, o Postgres procura em todas as partições. No vídeo eram 23
-- (medido antes do DROP); aqui, depois do DROP, são 11.
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF, TIMING OFF)
SELECT * FROM pedidos_part WHERE id = 12345678;

-- Com a data no filtro, só uma partição é lida
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF, TIMING OFF)
SELECT * FROM pedidos_part
 WHERE id = 12345678
   AND criado_em >= '2025-03-01' AND criado_em < '2025-04-01';

-- 11. Pegadinha: pedido de um mês sem partição
-- Este comando dá ERRO de propósito: não existe partição para dezembro de 2025
INSERT INTO pedidos_part VALUES (20000001, 1, 99.90, 'pago', '2025-12-05 10:00:00+00');
