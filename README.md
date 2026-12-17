# Tréninkový proces

Webová aplikace pro správu fotbalového týmu.

## Provoz

Aplikace se nasazuje přes Vercel z větve `main`. Pro změny použijte pull request; Vercel vytvoří náhledové nasazení.

Supabase poskytuje přihlášení a zabezpečené ukládání týmových dat. Prohlížeč používá pouze veřejný publishable klíč v `supabase-config.js`; klíč `service_role` do aplikace ani repozitáře nepatří.

## Databázové migrace

SQL soubory v `supabase/migrations` jsou seřazené podle data. První migrace vytvoří relační schéma a zásady RLS. Druhá vytvoří přechodnou tabulku `team_app_state`, která zachová přesný tvar původních JSON dat včetně původních ID. Záznam se rozdělí podle družstva a každé čtení i zápis kontroluje RLS podle přihlášeného člena.

Po aplikování migrací přihlášení povolí přístup pouze účtům s klubovým profilem. Místní data prohlížeče se při prvním přihlášení sama neodesílají. Aplikace je ponechá jako místní zálohu; uživatel je může stáhnout nebo výslovně sloučit do cloudu. U stejného ID má při sloučení přednost cloudový záznam.

## Data a tajné klíče

Aplikace dál uchovává místní kopii pro obnovu. Pravidelně stahujte také JSON zálohu mimo Supabase. Nepřidávejte do veřejného repozitáře osobní údaje hráčů, hesla ani tajné přístupové klíče.

Současná kompatibilní synchronizace ukládá úplné týmové JSON snímky v soukromé tabulce s RLS. Relace v ostatních tabulkách zůstávají zachované; postupný převod snímků na plně relační zápisy a přesun fotografií do Storage je další migrační fáze.
