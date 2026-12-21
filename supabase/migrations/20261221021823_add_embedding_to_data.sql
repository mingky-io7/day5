create extension if not exists vector with schema extensions;
alter table public.data add column embedding extensions.vector(768);
create index data_embedding_idx on public.data using hnsw (embedding extensions.vector_cosine_ops);
