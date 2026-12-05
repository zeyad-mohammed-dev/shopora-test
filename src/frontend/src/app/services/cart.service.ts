import { Injectable } from '@angular/core';
import { HttpClient } from '@angular/common/http';
import { BehaviorSubject, Observable, tap } from 'rxjs';

@Injectable({ providedIn: 'root' })
export class CartService {
  private apiUrl = '/api/cart';
  private countSubject = new BehaviorSubject<number>(0);
  count$ = this.countSubject.asObservable();

  // the app calls refreshCount() when it starts (calling it here would make the interceptor wait for this service)
  constructor(private http: HttpClient) {}

  // a visitor without an account keeps the cart under this id
  // get guestId(): string {
  //   let id = localStorage.getItem('guestId');
  //   if (!id) {
  //     id = crypto.randomUUID();
  //     localStorage.setItem('guestId', id);
  //   }
  //   return id;
  // }


get guestId(): string {
  let id = localStorage.getItem('guestId');

  if (!id) {
    if (typeof crypto.randomUUID === 'function') {
      id = crypto.randomUUID();
    } else {
      const bytes = crypto.getRandomValues(new Uint8Array(16));

      bytes[6] = (bytes[6] & 0x0f) | 0x40;
      bytes[8] = (bytes[8] & 0x3f) | 0x80;

      const hex = Array.from(bytes, (byte) =>
        byte.toString(16).padStart(2, '0'),
      ).join('');

      id = [
        hex.slice(0, 8),
        hex.slice(8, 12),
        hex.slice(12, 16),
        hex.slice(16, 20),
        hex.slice(20),
      ].join('-');
    }

    localStorage.setItem('guestId', id);
  }

  return id;
}


  getCart(): Observable<any> {
    return this.http.get<any>(this.apiUrl).pipe(tap((res) => this.countSubject.next(res.data.cart.itemsCount)));
  }

  add(productId: string, quantity = 1): Observable<any> {
    return this.http.post<any>(`${this.apiUrl}/items`, { productId, quantity }).pipe(tap((res) => this.countSubject.next(res.data.cart.itemsCount)));
  }

  setQuantity(productId: string, quantity: number): Observable<any> {
    return this.http.patch<any>(`${this.apiUrl}/items/${productId}`, { quantity }).pipe(tap((res) => this.countSubject.next(res.data.cart.itemsCount)));
  }

  remove(productId: string): Observable<any> {
    return this.http.delete<any>(`${this.apiUrl}/items/${productId}`).pipe(tap((res) => this.countSubject.next(res.data.cart.itemsCount)));
  }

  mergeGuestCart(): Observable<any> {
    return this.http
      .post<any>(`${this.apiUrl}/merge`, { guestId: this.guestId })
      .pipe(tap((res) => this.countSubject.next(res.data.cart.itemsCount)));
  }

  refreshCount() {
    this.getCart().subscribe({ error: () => this.countSubject.next(0) });
  }

  setCount(count: number) {
    this.countSubject.next(count);
  }
}
