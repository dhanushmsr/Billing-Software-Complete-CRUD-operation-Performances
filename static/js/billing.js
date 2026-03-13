/**
 * SmartBill Pro - Enterprise Billing Engine
 * High-Speed POS Terminal with Unique ID Tracking, Exchange, and Silent Printing
 */

let cart = [];
let currentLang = 'en'; 
let isExchangeMode = false;
let activeBillId = null;
let searchCache = []; // memory storage for search results

/**
 * Initialize: Set widths, focus search, and handle startup
 */
window.onload = function() {
    const receiptType = document.body.dataset.receipt;
    const printArea = document.querySelector('.print-area');

    if (printArea) {
        if (receiptType === 'thermal_2') printArea.style.width = '58mm';
        else if (receiptType === 'thermal_3') printArea.style.width = '80mm';
        else printArea.style.width = '104mm'; // 4-inch default
    }
    
    document.getElementById('prodSelect').focus();
    updatePreview();
};

/**
 * KEYBOARD SHORTCUTS
 * Ctrl+Enter: Print | F9: Focus Search | Esc: Clear UI
 */
document.addEventListener('keydown', function(event) {
    if (event.ctrlKey && event.key === 'Enter') {
        event.preventDefault();
        finalizeAndPrint();
    }
    if (event.key === 'F9') {
        event.preventDefault();
        document.getElementById('prodSelect').focus();
    }
    if (event.key === 'Escape') {
        clearSearchUI();
    }
});

/**
 * UI HELPERS: Search Bar Lock/Clear
 */
function clearSearchUI() {
    const input = document.getElementById('billSearchInput');
    const res = document.getElementById('billSearchResults');
    if(input) input.value = "";
    if(res) res.classList.add('hidden');
}

/**
 * UNIVERSAL BILL SEARCH (By ID, Name, or Phone)
 */
async function searchBills() {
    const inputField = document.getElementById('billSearchInput');
    const q = inputField.value.trim();
    if(!q) return;

    const container = document.getElementById('billSearchResults');
    container.innerHTML = `<div class="p-4 text-center text-slate-400 text-xs uppercase font-black tracking-widest">Searching...</div>`;
    container.classList.remove('hidden');

    try {
        const resp = await fetch(`/search_bill?q=${encodeURIComponent(q)}`);
        searchCache = await resp.json();
        renderSearchResults();
    } catch (e) {
        container.innerHTML = `<div class="p-4 text-center text-red-400 text-xs">Search failed.</div>`;
    }
}

function renderSearchResults() {
    const container = document.getElementById('billSearchResults');
    if(searchCache.length === 0) {
        container.innerHTML = `<div class="p-4 text-center text-slate-400 text-xs font-bold uppercase">No records found</div>`;
        return;
    }
    const walkCust = currentLang === 'en' ? 'Walking Customer' : 'நேரடி வாடிக்கையாளர்';
    
    container.innerHTML = searchCache.map((s, index) => `
        <div class="p-3 hover:bg-indigo-50 border-b flex justify-between items-center cursor-pointer transition">
            <div class="flex-grow" onclick="recallBill(${index})">
                <p class="font-black text-slate-800 uppercase text-sm">#${s.id} — ${s.name === 'Walking Customer' ? walkCust : s.name}</p>
                <p class="text-[10px] text-slate-400 font-bold uppercase tracking-widest">${s.date} | ${s.phone}</p>
            </div>
            <button onclick="reprintBill(${index})" class="bg-slate-900 text-white px-4 py-2 rounded-xl text-[10px] font-black uppercase shadow-sm hover:bg-black transition">Reprint</button>
        </div>
    `).join('');
}

/**
 * EXCHANGE MODE: Recall an existing bill to modify it
 */
function recallBill(index) {
    const data = searchCache[index];
    isExchangeMode = true;
    activeBillId = data.id;

    clearSearchUI();
    document.getElementById('exchangeModeBar').classList.remove('hidden');
    document.getElementById('activeBillIdDisplay').innerText = data.id;
    document.getElementById('displayBillId').innerText = "#" + data.id;

    document.getElementById('buyerName').value = data.name;
    document.getElementById('buyerPhone').value = data.phone;
    document.getElementById('cashDiscount').value = data.discount;

    // Sync GST rates from master list to prevent calculation drift
    cart = data.items.map(i => {
        const prodOpt = document.querySelector(`#prodSelect option[value="${i.id}"]`);
        const currentGst = prodOpt ? parseFloat(prodOpt.getAttribute('data-gst')) : 0;
        return {
            id: i.id.toString(),
            en: i.name,
            ta: i.name,
            price: i.price,
            qty: i.qty,
            gst: currentGst
        };
    });

    updatePreview();
}

/**
 * REPRINT: Prints without saving to DB
 */
function reprintBill(index) {
    const data = searchCache[index];
    const originalCart = [...cart];
    const originalBuyer = { 
        n: document.getElementById('buyerName').value, 
        p: document.getElementById('buyerPhone').value, 
        d: document.getElementById('cashDiscount').value, 
        id: document.getElementById('displayBillId').innerText 
    };

    clearSearchUI();
    cart = data.items.map(i => ({ id: i.id, en: i.name, ta: i.name, price: i.price, qty: i.qty, gst: 0 }));
    document.getElementById('buyerName').value = data.name;
    document.getElementById('buyerPhone').value = data.phone;
    document.getElementById('displayBillId').innerText = "#" + data.id;
    
    updatePreview();
    setTimeout(() => {
        window.print();
        // Restore current working session
        cart = originalCart;
        document.getElementById('buyerName').value = originalBuyer.n;
        document.getElementById('buyerPhone').value = originalBuyer.p;
        document.getElementById('cashDiscount').value = originalBuyer.d;
        document.getElementById('displayBillId').innerText = originalBuyer.id;
        updatePreview();
    }, 500);
}

function cancelExchange() {
    isExchangeMode = false; activeBillId = null; cart = [];
    document.getElementById('displayBillId').innerText = "#NEW";
    document.getElementById('buyerName').value = ""; 
    document.getElementById('buyerPhone').value = "";
    document.getElementById('cashDiscount').value = ""; 
    document.getElementById('exchangeModeBar').classList.add('hidden');
    updatePreview();
}

/**
 * CART OPERATIONS
 */
function addItem() {
    const sel = document.getElementById('prodSelect');
    const opt = sel.options[sel.selectedIndex];
    if(!opt.value) return;

    const existing = cart.find(i => i.id === opt.value);
    if(existing) {
        existing.qty += 1;
    } else {
        cart.push({
            id: opt.value,
            en: opt.getAttribute('data-en'),
            ta: opt.getAttribute('data-ta'),
            price: parseFloat(opt.getAttribute('data-price')),
            gst: parseFloat(opt.getAttribute('data-gst')),
            qty: 1
        });
    }
    sel.selectedIndex = 0;
    updatePreview();
}

function changeQty(index, delta) {
    if (cart[index].qty + delta > 0) {
        cart[index].qty += delta;
    } else {
        cart.splice(index, 1);
    }
    updatePreview();
}

function updateQty(index, val) {
    let q = parseInt(val);
    cart[index].qty = q > 0 ? q : 1;
    updatePreview();
}

/**
 * REAL-TIME RENDERING & CALCULATION
 */
function updatePreview() {
    const body = document.getElementById('previewBody');
    const cartList = document.getElementById('cartItems');
    const buyerPrev = document.getElementById('previewBuyer');
    
    body.innerHTML = ""; cartList.innerHTML = "";
    let sub = 0, taxTotal = 0;

    const walkCust = currentLang === 'en' ? 'Walking Customer' : 'நேரடி வாடிக்கையாளர்';
    const bName = document.getElementById('buyerName').value || walkCust;
    const bPhone = document.getElementById('buyerPhone').value || "N/A";
    
    const toLabel = currentLang === 'en' ? 'To' : 'பெறுநர்';
    const phoneLabel = currentLang === 'en' ? 'Phone' : 'தொலைபேசி';

    buyerPrev.innerHTML = `<div><strong>${toLabel}:</strong> ${bName}</div><div><strong>${phoneLabel}:</strong> ${bPhone}</div>`;

    cart.forEach((item, index) => {
        const name = currentLang === 'en' ? item.en : item.ta;
        const lineBase = item.price * item.qty;
        const lineTax = (lineBase * (item.gst || 0)) / 100;
        
        sub += lineBase; 
        taxTotal += lineTax;

        // Print Receipt Rows
        body.innerHTML += `
            <tr style="border-bottom: 0.5px solid #000;">
                <td style="padding: 4px 0; font-size: 11px;">${name} x ${item.qty}</td>
                <td style="text-align: right; font-size: 11px;">₹${item.price.toFixed(2)}</td>
                <td style="text-align: right; font-weight: 900; font-size: 11px;">₹${(lineBase + lineTax).toFixed(2)}</td>
            </tr>`;
        
        // Billing Screen Rows
        cartList.innerHTML += `
            <tr class="hover:bg-slate-50 border-b transition">
                <td class="p-4">
                    <div class="font-black text-slate-800 uppercase text-xs">${name}</div>
                    <div class="text-[9px] text-slate-400 font-black uppercase tracking-widest">${currentLang === 'en' ? item.ta : item.en}</div>
                </td>
                <td class="p-4 text-center font-mono font-bold text-indigo-600">₹${item.price.toFixed(2)}</td>
                <td class="p-4">
                    <div class="flex items-center justify-center gap-2">
                        <button onclick="changeQty(${index}, -1)" class="w-8 h-8 bg-slate-100 rounded-xl font-black text-slate-600 hover:bg-slate-200 transition">-</button>
                        <input type="number" value="${item.qty}" onchange="updateQty(${index}, this.value)" class="w-12 text-center bg-slate-50 rounded-lg font-black border-none focus:ring-2 focus:ring-indigo-400"> 
                        <button onclick="changeQty(${index}, 1)" class="w-8 h-8 bg-slate-100 rounded-xl font-black text-slate-600 hover:bg-slate-200 transition">+</button>
                    </div>
                </td>
                <td class="p-4 text-right">
                    <button onclick="cart.splice(${index},1);updatePreview()" class="text-red-300 hover:text-red-600 transition">
                        <svg class="w-5 h-5 ml-auto" fill="none" stroke="currentColor" viewBox="0 0 24 24"><path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M19 7l-.867 12.142A2 2 0 0116.138 21H7.862a2 2 0 01-1.995-1.858L5 7m5 4v6m4-6v6m1-10V4a1 1 0 00-1-1h-4a1 1 0 00-1 1v3M4 7h16"></path></svg>
                    </button>
                </td>
            </tr>`;
    });

    if (cart.length === 0) body.innerHTML = `<tr><td colspan="3" class="text-center py-10 text-slate-300 uppercase text-[10px] font-black tracking-widest">No Active Items</td></tr>`;

    const cashDisc = parseFloat(document.getElementById('cashDiscount').value) || 0;
    const finalTotal = Math.max(0, (sub + taxTotal) - cashDisc);

    document.getElementById('subtotal').innerText = sub.toFixed(2);
    document.getElementById('taxTotal').innerText = taxTotal.toFixed(2);
    document.getElementById('discountAmount').innerText = cashDisc.toFixed(2);
    document.getElementById('grandTotal').innerText = finalTotal.toFixed(2);
    document.getElementById('liveDate').innerText = new Date().toLocaleString(currentLang === 'en' ? 'en-IN' : 'ta-IN');
}

/**
 * SAVE & PRINT ENGINE
 */
async function finalizeAndPrint() {
    if (cart.length === 0) return alert("Terminal: Cart is empty!");

    const billData = {
        sale_id: activeBillId,
        name: document.getElementById('buyerName').value,
        phone: document.getElementById('buyerPhone').value,
        total: parseFloat(document.getElementById('grandTotal').innerText),
        discount_given: parseFloat(document.getElementById('cashDiscount').value) || 0,
        items: cart.map(i => ({ id: i.id, qty: i.qty, price: i.price }))
    };

    // Determine if we are creating a new sale or updating an exchange
    const endpoint = isExchangeMode ? '/update_existing_bill' : '/record_sale';

    try {
        const response = await fetch(endpoint, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify(billData)
        });

        const result = await response.json();

        if (response.ok) {
            const finalId = isExchangeMode ? activeBillId : result.bill_id;
            document.getElementById('displayBillId').innerText = "#" + finalId;
            
            // Trigger OS Print Dialog
            window.print();
            
            // Reset Terminal for next customer
            cancelExchange(); 
            clearSearchUI();
            document.getElementById('prodSelect').focus();
        } else {
            alert("Database Error: " + result.error);
        }
    } catch (e) {
        alert("Terminal Offline: Connection to database failed.");
    }
}

/**
 * UI: Language Switcher
 */
function toggleLang() {
    currentLang = currentLang === 'en' ? 'ta' : 'en';
    const langBtn = document.getElementById('langBtn');
    langBtn.innerText = currentLang === 'en' ? 'English' : 'தமிழ்';
    updatePreview();
    if(!document.getElementById('billSearchResults').classList.contains('hidden')) renderSearchResults();
}

/**
 * Click-Outside Closer for Search Results
 */
document.addEventListener('click', (e) => {
    const res = document.getElementById('billSearchResults');
    const input = document.getElementById('billSearchInput');
    if (res && !res.contains(e.target) && e.target !== input) res.classList.add('hidden');
});