-- Esquema completo para Sistema de Pedidos WhatsApp IA (pedidos-d)
-- Compatible con Supabase Self-Hosted y Supabase Cloud

-- 1. Extensión pg_net para disparar el webhook de notificaciones Web Push
CREATE EXTENSION IF NOT EXISTS pg_net;

-- 2. Enum de estados de pedido
DO $$ BEGIN
  CREATE TYPE public.order_status AS ENUM ('pending', 'confirmed', 'cancelled');
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;

-- 3. Tabla de clientes (UNIQUE en phone requerido por upsert on_conflict=phone del bot)
CREATE TABLE IF NOT EXISTS public.customers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  phone text UNIQUE NOT NULL,
  name text NOT NULL,
  address text,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- 4. Tabla de productos / precios
CREATE TABLE IF NOT EXISTS public.products (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL,
  price numeric NOT NULL,
  category text,
  available boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- 5. Tabla de sabores
CREATE TABLE IF NOT EXISTS public.flavors (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL,
  available boolean NOT NULL DEFAULT true
);

-- 6. Tabla de pedidos
CREATE TABLE IF NOT EXISTS public.orders (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  customer_id uuid REFERENCES public.customers(id) ON DELETE SET NULL,
  customer_name text,
  status public.order_status NOT NULL DEFAULT 'pending',
  total numeric NOT NULL,
  delivery_type text,
  delivery_address text,
  delivery_time text,
  notes text,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- 7. Tabla de items de pedido
CREATE TABLE IF NOT EXISTS public.order_items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id uuid NOT NULL REFERENCES public.orders(id) ON DELETE CASCADE,
  product_id uuid REFERENCES public.products(id) ON DELETE SET NULL,
  quantity integer NOT NULL,
  unit_price numeric NOT NULL
);

-- 8. Tabla de sabores por item
CREATE TABLE IF NOT EXISTS public.order_item_flavors (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_item_id uuid NOT NULL REFERENCES public.order_items(id) ON DELETE CASCADE,
  flavor_id uuid NOT NULL REFERENCES public.flavors(id) ON DELETE CASCADE,
  quantity integer NOT NULL
);

-- 9. Tabla de suscripciones Web Push
CREATE TABLE IF NOT EXISTS public.push_subscriptions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  endpoint text UNIQUE NOT NULL,
  p256dh text NOT NULL,
  auth text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- 10. Permisos para roles anon / authenticated / service_role (panel interno sin login)
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
GRANT ALL ON ALL TABLES IN SCHEMA public TO anon, authenticated, service_role;
GRANT ALL ON ALL SEQUENCES IN SCHEMA public TO anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role;

-- 11. Habilitar Realtime en public.orders
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime'
      AND schemaname = 'public'
      AND tablename = 'orders'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.orders;
  END IF;
END $$;

-- 12. Trigger Database Webhook -> POST /api/push/send al insertar un pedido
CREATE OR REPLACE FUNCTION public.notify_new_order_push()
RETURNS trigger AS $$
BEGIN
  PERFORM net.http_post(
    url := 'https://pedidos-d.crisran.com/api/push/send',
    headers := '{"Content-Type": "application/json"}'::jsonb,
    body := jsonb_build_object(
      'type', 'INSERT',
      'table', 'orders',
      'record', to_jsonb(NEW)
    )
  );
  RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

DROP TRIGGER IF EXISTS on_order_created_push ON public.orders;
CREATE TRIGGER on_order_created_push
  AFTER INSERT ON public.orders
  FOR EACH ROW
  EXECUTE FUNCTION public.notify_new_order_push();

-- 13. Datos semilla iniciales (solo si las tablas están vacías)
INSERT INTO public.products (name, price, category, available)
SELECT v.name, v.price, v.category, v.available
FROM (VALUES
  ('Empanada individual', 2500, 'precio', true),
  ('Media docena', 15000, 'precio', true),
  ('Docena', 25000, 'precio', true)
) AS v(name, price, category, available)
WHERE NOT EXISTS (SELECT 1 FROM public.products WHERE name = v.name);

INSERT INTO public.flavors (name, available)
SELECT v.name, v.available
FROM (VALUES
  ('Carne suave', true),
  ('Carne picante', true),
  ('Pollo', true),
  ('Jamón y queso', true),
  ('Humita', true),
  ('Verdura', true)
) AS v(name, available)
WHERE NOT EXISTS (SELECT 1 FROM public.flavors WHERE name = v.name);
