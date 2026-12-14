# Banco de Dados Turbinado

Comandos SQL dos laboratórios do canal **Banco de Dados Turbinado** no YouTube, para você copiar e rodar.

| Vídeo | Comandos |
|---|---|
| Laboratório: OFFSET lento x paginação pela chave | [paginacao-offset/comandos.sql](paginacao-offset/comandos.sql) |
| Laboratório: DELETE não libera disco, particionamento resolve | [particionamento/comandos.sql](particionamento/comandos.sql) |

## Como rodar

Os vídeos usam o PostgreSQL 19 com a configuração padrão, rodando no Docker.

1. Suba o Postgres:

   ```bash
   docker run -d --name pg-lab -e POSTGRES_PASSWORD=postgres postgres:19
   ```

2. Abra o psql:

   ```bash
   docker exec -it pg-lab psql -U postgres
   ```

3. Copie os comandos do arquivo `.sql` e cole no psql, um bloco de cada vez, acompanhando o vídeo.

Para rodar um arquivo inteiro de uma vez, execute na pasta do repositório:

```bash
docker exec -i pg-lab psql -U postgres < particionamento/comandos.sql
```

Os arquivos usam comandos do psql, como `\timing` e `\gexec`. Por isso, rode-os no psql: em outros clientes SQL esses comandos não funcionam.

Cada laboratório cria 20 milhões de linhas e ocupa de 2 a 4 GB no disco. Para apagar tudo no fim:

```bash
docker rm -f pg-lab
```
