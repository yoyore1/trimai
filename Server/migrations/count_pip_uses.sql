-- How many questions each plan asked today, so nobody can run up the bill. "person" is a one-way mark of the purchase, not a name or an account.
create table public.pip_uses (
  person text not null,
  day date not null default current_date,
  uses integer not null default 0,
  primary key (person, day)
);
alter table public.pip_uses enable row level security;
revoke all on public.pip_uses from anon, authenticated;

create function public.count_pip_use(person text, most_each integer, most_together integer) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  counted integer;
begin
  delete from public.pip_uses where day < current_date - 1;
  insert into public.pip_uses as p (person, uses) values (count_pip_use.person, 1)
    on conflict on constraint pip_uses_pkey do update set uses = p.uses + 1 returning uses into counted;
  if counted > most_each then return false; end if;
  insert into public.pip_uses as p (person, uses) values ('everyone', 1)
    on conflict on constraint pip_uses_pkey do update set uses = p.uses + 1 returning uses into counted;
  return counted <= most_together;
end $$;
revoke execute on function public.count_pip_use(text, integer, integer) from public, anon, authenticated;
grant execute on function public.count_pip_use(text, integer, integer) to service_role;
