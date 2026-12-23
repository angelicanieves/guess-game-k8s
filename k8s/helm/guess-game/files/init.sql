-- Executado pelo Postgres apenas na primeira inicialização (volume vazio).
-- Mesma definição criada pelo backend (repository/postgres.py). Criar a tabela
-- aqui evita que várias réplicas do backend disputem a criação ao subir juntas.
CREATE TABLE IF NOT EXISTS game (
    game_id TEXT PRIMARY KEY,
    password TEXT,
    attempts INTEGER
);
