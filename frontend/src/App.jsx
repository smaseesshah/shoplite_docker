import { useCallback, useEffect, useState } from 'react';
import { api } from './api.js';

const SERVICES = ['catalog', 'inventory', 'orders'];

function StatusBar() {
  const [status, setStatus] = useState({});

  useEffect(() => {
    const check = () =>
      SERVICES.forEach((s) =>
        api
          .health(s)
          .then((b) => setStatus((prev) => ({ ...prev, [s]: b.status === 'ok' })))
          .catch(() => setStatus((prev) => ({ ...prev, [s]: false }))),
      );
    check();
    const timer = setInterval(check, 5000);
    return () => clearInterval(timer);
  }, []);

  return (
    <div className="status-bar">
      {SERVICES.map((s) => (
        <span key={s} className={status[s] === undefined ? 'pending' : status[s] ? 'up' : 'down'}>
          {s}
        </span>
      ))}
    </div>
  );
}

function Products({ products }) {
  const formatPrice = (price) =>
    new Intl.NumberFormat('en-IN', { style: 'currency', currency: 'INR' }).format(price);

  return (
    <section className="panel">
      <div className="section-heading">
        <div>
          <p className="eyebrow">Catalog</p>
          <h2>Products</h2>
        </div>
        <span className="count">{products.length} items</span>
      </div>
      {products.length === 0 ? (
        <p className="empty-state">No products are available right now.</p>
      ) : (
        <div className="table-wrap">
          <table>
            <thead>
              <tr><th>Product</th><th>Price</th><th>Availability</th></tr>
            </thead>
            <tbody>
              {products.map((p) => (
                <tr key={p.id}>
                  <td><span className="product-name">{p.name}</span><span className="product-id">#{p.id}</span></td>
                  <td className="price">{formatPrice(p.price)}</td>
                  <td>
                    {p.stock === undefined
                      ? <span className="availability unknown">Unknown</span>
                      : p.stock > 0
                        ? <span className="availability in-stock">In stock · {p.stock}</span>
                        : <span className="availability out">Out of stock</span>}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </section>
  );
}

function OrderForm({ products, onOrdered }) {
  const [productId, setProductId] = useState('');
  const [quantity, setQuantity] = useState(1);
  const [message, setMessage] = useState('');
  const [submitting, setSubmitting] = useState(false);

  useEffect(() => {
    if (products.length > 0 && !products.some((p) => p.id === Number(productId))) {
      setProductId(String(products[0].id));
    }
  }, [products, productId]);

  const selected = products.find((p) => p.id === Number(productId));
  const formatPrice = (price) =>
    new Intl.NumberFormat('en-IN', { style: 'currency', currency: 'INR' }).format(price);

  const submit = async (e) => {
    e.preventDefault();
    setSubmitting(true);
    setMessage('');
    try {
      const order = await api.createOrder(Number(productId), Number(quantity));
      setMessage(`Order #${order.id} placed successfully · ${formatPrice(order.total)}`);
      await onOrdered();
    } catch (err) {
      setMessage(`Failed: ${err.message}`);
    } finally {
      setSubmitting(false);
    }
  };

  return (
    <section className="panel order-panel">
      <div className="section-heading">
        <div>
          <p className="eyebrow">Checkout</p>
          <h2>Place an order</h2>
        </div>
      </div>
      <form onSubmit={submit} className="order-form">
        <label>
          <span>Product</span>
          <select value={productId} onChange={(e) => setProductId(e.target.value)} disabled={products.length === 0}>
            {products.map((p) => (
              <option key={p.id} value={p.id} disabled={p.stock === 0}>
                {p.name}{p.stock === 0 ? ' (out of stock)' : ''}
              </option>
            ))}
          </select>
        </label>
        <label>
          <span>Quantity</span>
          <input type="number" min="1" max={selected?.stock || undefined} value={quantity}
            onChange={(e) => setQuantity(e.target.value)} required step="1" />
        </label>
        <button type="submit" disabled={products.length === 0 || submitting || selected?.stock === 0}>
          {submitting ? 'Placing order...' : 'Place order'}
        </button>
      </form>
      {message && <p className={message.startsWith('Failed') ? 'form-message error' : 'form-message success'}>{message}</p>}
    </section>
  );
}

function Orders({ orders }) {
  const formatPrice = (price) =>
    new Intl.NumberFormat('en-IN', { style: 'currency', currency: 'INR' }).format(price);

  return (
    <section className="panel">
      <div className="section-heading">
        <div>
          <p className="eyebrow">Recent activity</p>
          <h2>Orders</h2>
        </div>
        <span className="count">{orders.length} orders</span>
      </div>
      {orders.length === 0 ? (
        <p className="empty-state">No orders have been placed yet.</p>
      ) : (
        <div className="table-wrap">
          <table>
            <thead>
              <tr><th>Order</th><th>Product</th><th>Qty</th><th>Total</th><th>Created</th></tr>
            </thead>
            <tbody>
              {orders.map((o) => (
                <tr key={o.id}>
                  <td><span className="product-name">#{o.id}</span></td>
                  <td>Product #{o.productId}</td>
                  <td>{o.quantity}</td>
                  <td className="price">{formatPrice(o.total)}</td>
                  <td>{new Date(o.createdAt).toLocaleString()}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </section>
  );
}

export default function App() {
  const [products, setProducts] = useState([]);
  const [orders, setOrders] = useState([]);
  const [error, setError] = useState('');

  const load = useCallback(async () => {
    try {
      const list = await api.products();
      const withStock = await Promise.all(
        list.map((p) =>
          api.stock(p.id).then((s) => ({ ...p, stock: s.quantity })).catch(() => p),
        ),
      );
      setProducts(withStock);
      setOrders(await api.orders().catch(() => []));
      setError('');
    } catch (err) {
      setError(`Could not load products: ${err.message}`);
    }
  }, []);

  useEffect(() => {
    load();
  }, [load]);

  return (
    <main>
      <header>
        <h1>ShopLite</h1>
        <StatusBar />
      </header>
      {error && <p className="error">{error}</p>}
      <Products products={products} />
      <OrderForm products={products} onOrdered={load} />
      <Orders orders={orders} />
    </main>
  );
}
