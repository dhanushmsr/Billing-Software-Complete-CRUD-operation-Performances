from flask import Flask, render_template, request, redirect, url_for, session, flash, jsonify
from flask_sqlalchemy import SQLAlchemy
from werkzeug.utils import secure_filename
from datetime import datetime, timedelta
import os
import json
import webbrowser
import sys
import subprocess
import platform
import hashlib
import uuid
from threading import Timer

# --- PYINSTALLER PATH COMPATIBILITY ---
def resource_path(relative_path):
    try:
        base_path = sys._MEIPASS
    except Exception:
        base_path = os.path.abspath(".")
    return os.path.join(base_path, relative_path)

app = Flask(__name__, 
            template_folder=resource_path('templates'),
            static_folder=resource_path('static'))

import secrets
app.secret_key = os.environ.get("FLASK_SECRET_KEY") or secrets.token_hex(32)

# --- PERSISTENT DATABASE PATH LOGIC ---
if getattr(sys, 'frozen', False):
    # If running as EXE, save database in the same folder as the EXE file
    basedir = os.path.dirname(sys.executable)
else:
    # If running as standard script, save in the current project folder
    basedir = os.path.abspath(os.path.dirname(__file__))

db_path = os.path.join(basedir, 'database.db')
app.config['SQLALCHEMY_DATABASE_URI'] = 'sqlite:///' + db_path

app.config['UPLOAD_FOLDER'] = 'static/uploads/'
app.config['SQLALCHEMY_TRACK_MODIFICATIONS'] = False

# --- SECURITY & SESSION CONFIG ---
app.permanent_session_lifetime = timedelta(minutes=30)

# Supply LEGACY_LICENSE_SALT via environment when running the legacy Flask app.
SECRET_SALT = os.environ.get("LEGACY_LICENSE_SALT", "")

if not os.path.exists(app.config['UPLOAD_FOLDER']):
    os.makedirs(app.config['UPLOAD_FOLDER'])

db = SQLAlchemy(app)

# --- DATABASE MODELS ---

class Product(db.Model):
    id = db.Column(db.Integer, primary_key=True)
    name_en = db.Column(db.String(100))
    name_ta = db.Column(db.String(100))
    price = db.Column(db.Float)
    gst = db.Column(db.Float, default=0.0) 
    stock = db.Column(db.Integer)

class Company(db.Model):
    id = db.Column(db.Integer, primary_key=True)
    name = db.Column(db.String(100))
    logo = db.Column(db.String(200))
    address = db.Column(db.Text)
    machine_lock = db.Column(db.String(255))

class Sale(db.Model):
    id = db.Column(db.Integer, primary_key=True)
    customer_name = db.Column(db.String(100), nullable=True)
    customer_phone = db.Column(db.String(20), nullable=True)
    total_amount = db.Column(db.Float)       
    discount_amount = db.Column(db.Float)    
    items_json = db.Column(db.Text) 
    timestamp = db.Column(db.DateTime, default=datetime.now)

class SystemSetting(db.Model):
    id = db.Column(db.Integer, primary_key=True)
    key = db.Column(db.String(50), unique=True)
    value = db.Column(db.String(200))

with app.app_context():
    db.create_all()
    if not SystemSetting.query.filter_by(key='admin_password').first():
        db.session.add(SystemSetting(key='admin_password', value='1234'))
        db.session.add(SystemSetting(key='master_pin', value='0000'))
        db.session.commit()

# --- SECURITY ENGINE (CHALLENGE-RESPONSE) ---

def get_hwid():
    """Generates a unique hardware hash for the machine."""
    try:
        if platform.system() == "Windows":
            cmd = 'wmic baseboard get serialnumber'
            serial = subprocess.check_output(cmd, shell=True).decode().split('\n')[1].strip()
            return hashlib.sha256(serial.encode()).hexdigest().upper()
        return "DEV-STATION-NON-WIN"
    except:
        return "HARDWARE-LOCK-ERR"

def generate_expected_response(challenge_id):
    """The algorithm that validates the activation key based on the machine ID."""
    raw_data = challenge_id.strip().upper() + SECRET_SALT
    return hashlib.sha256(raw_data.encode()).hexdigest()[:10].upper()

@app.before_request
def security_gatekeeper():
    # Public routes that don't need activation check
    public_endpoints = ['setup', 'static', 'login', 'logout', 'secret_keygen', 'search_bill', 'shutdown_system', 'reset_password']
    if request.endpoint in public_endpoints or not request.endpoint:
        return

    company = Company.query.first()
    if not company:
        return redirect(url_for('setup'))

    # Verify Hardware Binding
    if company.machine_lock and company.machine_lock != get_hwid():
        return "<h1>LICENSE ERROR: Hardware Mismatch</h1><p>Contact Developer.</p>", 403

    # Admin route protection
    admin_protected = ['admin', 'inventory', 'admin_post', 'delete_sale', 'edit_product', 'delete_product']
    if request.endpoint in admin_protected:
        if not session.get('admin'):
            flash("Admin Authorization Required", "error")
            return redirect(url_for('login'))

# --- SYSTEM SHUTDOWN ROUTE ---
@app.route('/shutdown_system', methods=['POST'])
def shutdown_system():
    if not session.get('admin'):
        return jsonify({"success": False, "message": "Unauthorized"}), 403
    def kill_process():
        os._exit(0)
    Timer(1.0, kill_process).start()
    return jsonify({"success": True, "message": "System is shutting down..."})

# --- PASSWORD RESET ROUTE ---
@app.route('/reset_password', methods=['GET', 'POST'])
def reset_password():
    master_pin_setting = SystemSetting.query.filter_by(key='master_pin').first()
    
    if request.method == 'POST':
        entered_pin = request.form.get('pin')
        new_pass = request.form.get('new_pass')
        
        if entered_pin == master_pin_setting.value:
            admin_pass_setting = SystemSetting.query.filter_by(key='admin_password').first()
            admin_pass_setting.value = new_pass
            db.session.commit()
            flash("Password Reset Successful! Login with your new password.", "success")
            return redirect(url_for('login'))
        else:
            flash("Invalid Master Recovery PIN!", "error")
            
    full_hwid = get_hwid()
    challenge_id = full_hwid[:12]
    return render_template('reset.html', challenge_id=challenge_id)

# --- INVENTORY PRODUCT MANAGEMENT ---

@app.route('/edit_product/<int:id>', methods=['POST'])
def edit_product(id):
    p = Product.query.get(id)
    if p:
        try:
            p.name_en = request.form.get('name_en')
            p.name_ta = request.form.get('name_ta')
            p.price = float(request.form.get('price', 0))
            p.gst = float(request.form.get('gst', 0))
            p.stock = int(request.form.get('stock', 0))
            db.session.commit()
            flash("Product updated successfully!", "success")
        except Exception as e:
            db.session.rollback()
            flash("Error updating product.", "error")
    return redirect(url_for('inventory'))

@app.route('/delete_product/<int:id>')
def delete_product(id):
    p = Product.query.get(id)
    if p:
        try:
            db.session.delete(p)
            db.session.commit()
            flash("Product deleted successfully.", "success")
        except Exception as e:
            db.session.rollback()
            flash("Error deleting product.", "error")
    return redirect(url_for('inventory'))

# --- HIDDEN DEVELOPER KEY GENERATOR ROUTE ---
@app.route('/generate_license/<string:pin>/<string:c_id>')
def secret_keygen(pin, c_id):
    import hmac
    from markupsafe import escape
    configured_pin = os.environ.get("LEGACY_KEYGEN_PIN", "")
    if not configured_pin or not SECRET_SALT or not hmac.compare_digest(pin, configured_pin):
        return "Access Denied", 403
    response_key = generate_expected_response(c_id)
    safe_c_id = escape(c_id)
    safe_key = escape(response_key)
    return f"""
    <div style="font-family:sans-serif; text-align:center; margin-top:100px;">
        <p style="color:gray; font-size:12px; font-weight:bold; text-transform:uppercase;">Developer Tool</p>
        <h2>Activation Key for ID: {safe_c_id}</h2>
        <h1 style="color:#4f46e5; font-size:50px; border:3px dashed #4f46e5; display:inline-block; padding:20px; border-radius:20px;">{safe_key}</h1>
        <p><a href="/setup">Back to Setup</a></p>
    </div>
    """

# --- ACTIVATION & SETUP ---

@app.route('/setup', methods=['GET', 'POST'])
def setup():
    if Company.query.first(): 
        return redirect(url_for('index'))
    
    full_hwid = get_hwid()
    challenge_id = full_hwid[:12] 

    if request.method == 'POST':
        user_response_key = request.form.get('activation_key', '').strip().upper()
        expected_key = generate_expected_response(challenge_id)
        
        if user_response_key == expected_key:
            file = request.files.get('logo')
            filename = secure_filename(file.filename) if file else "default.png"
            if file: file.save(os.path.join(app.config['UPLOAD_FOLDER'], filename))
            
            db.session.add(Company(
                name=request.form.get('comp_name'), 
                address=request.form.get('comp_address'), 
                logo=filename, 
                machine_lock=full_hwid 
            ))
            db.session.commit()
            return redirect(url_for('index'))
        else:
            flash("Invalid Activation Key!", "error")
            
    return render_template('setup.html', challenge_id=challenge_id)

# --- CORE ROUTES ---

@app.route('/login', methods=['GET', 'POST'])
def login():
    if request.method == 'POST':
        password_attempt = request.form.get('pass')
        stored_pass = SystemSetting.query.filter_by(key='admin_password').first().value
        
        if password_attempt == stored_pass:
            session.permanent = True 
            session['admin'] = True
            return redirect(url_for('admin'))
            
        flash('Invalid Security Password!', 'error')
    return render_template('login.html')

@app.route('/logout')
def logout():
    session.clear()
    return redirect(url_for('login'))

@app.route('/')
def index():
    company = Company.query.first()
    low_stock = Product.query.filter(Product.stock < 10).count()
    last_sale = Sale.query.order_by(Sale.id.desc()).first()
    last_amt = last_sale.total_amount if last_sale else 0.00
    return render_template('index.html', company=company, low_stock_count=low_stock, last_bill_amount=last_amt)

@app.route('/billing')
def billing():
    return render_template('billing.html', products=Product.query.all(), company=Company.query.first())

@app.route('/search_bill')
def search_bill():
    q = request.args.get('q', '').strip()
    if not q: return jsonify([])
    
    try:
        if q.isdigit():
            sales = Sale.query.filter((Sale.id == int(q)) | (Sale.customer_phone.contains(q))).all()
        else:
            sales = Sale.query.filter(Sale.customer_name.ilike(f"%{q}%")).all()
            
        return jsonify([{
            "id": s.id, "name": s.customer_name or "Walking Customer",
            "phone": s.customer_phone or "N/A", "total": s.total_amount,
            "discount": s.discount_amount, "items": json.loads(s.items_json),
            "date": s.timestamp.strftime('%d-%m-%Y %I:%M %p')
        } for s in sales])
    except:
        return jsonify([])

@app.route('/record_sale', methods=['POST'])
def record_sale():
    data = request.json
    bill_id = data.get('bill_id') 
    try:
        detailed_items = []
        if bill_id:
            old_sale = Sale.query.get(bill_id)
            if old_sale:
                for item in json.loads(old_sale.items_json):
                    p = Product.query.get(item['id'])
                    if p: p.stock += item['qty']

        for item in data.get('items'):
            p = Product.query.get(item['id'])
            if p:
                if p.stock < item['qty']: return jsonify({"error": "Stock Low"}), 400
                p.stock -= item['qty']
                detailed_items.append({
                    "id": p.id, "name": p.name_en, "qty": item['qty'], 
                    "price": item['price'], "gst_pc": p.gst
                })
        
        if bill_id:
            sale = Sale.query.get(bill_id)
            sale.customer_name = data.get('name'); sale.customer_phone = data.get('phone')
            sale.total_amount = data.get('total'); sale.discount_amount = data.get('discount_given')
            sale.items_json = json.dumps(detailed_items)
        else:
            sale = Sale(customer_name=data.get('name'), customer_phone=data.get('phone'),
                        total_amount=data.get('total'), discount_amount=data.get('discount_given'),
                        items_json=json.dumps(detailed_items))
            db.session.add(sale)

        db.session.commit()
        return jsonify({"status": "success", "bill_id": sale.id})
    except Exception as e:
        db.session.rollback(); return jsonify({"error": str(e)}), 500

@app.route('/admin')
def admin():
    query = Sale.query
    single = request.args.get('single_date')
    display_date = f"Today ({datetime.now().strftime('%d-%m-%Y')})"
    if single:
        d = datetime.strptime(single, '%Y-%m-%d').date()
        query = query.filter(db.func.date(Sale.timestamp) == d)
        display_date = d.strftime('%d-%m-%Y')
    else:
        query = query.filter(db.func.date(Sale.timestamp) == datetime.now().date())

    sales = query.order_by(Sale.id.desc()).all()
    total_rev = sum(s.total_amount for s in sales)
    total_tax = 0
    for s in sales:
        items = json.loads(s.items_json)
        for item in items:
            rate = item.get('gst_pc', 0) / 100
            total_tax += (item['price'] * item['qty']) * (rate / (1 + rate))

    stats = {'total_revenue': total_rev, 'tax_collected': total_tax, 'net_income': total_rev - total_tax}
    return render_template('admin.html', products=Product.query.all(), sales=sales, stats=stats, display_date=display_date, company=Company.query.first())

@app.route('/inventory')
def inventory():
    products = Product.query.order_by(Product.id.desc()).all()
    return render_template('inventory.html', products=products, company=Company.query.first())

@app.route('/admin_post', methods=['POST'])
def admin_post():
    if 'add_product' in request.form:
        try:
            db.session.add(Product(
                name_en=request.form.get('name_en'), name_ta=request.form.get('name_ta'), 
                price=float(request.form.get('price', 0)), gst=float(request.form.get('gst', 0)), 
                stock=int(request.form.get('stock', 0))
            ))
            db.session.commit(); flash("Product saved!", "success")
        except:
            db.session.rollback(); flash("Error saving product", "error")
    return redirect(url_for('admin'))

@app.route('/process_exchange', methods=['POST'])
def process_exchange():
    data = request.json
    sale = Sale.query.get(data.get('sale_id'))
    if not sale: return jsonify({"error": "Not found"}), 404
    try:
        for ret in data.get('returns'):
            p = Product.query.get(ret['id'])
            if p: p.stock += ret['qty']
        for add in data.get('additions'):
            p = Product.query.get(add['id'])
            if p and p.stock >= add['qty']: p.stock -= add['qty']
        sale.items_json = json.dumps(data.get('final_items_list'))
        sale.total_amount = data.get('new_total'); db.session.commit()
        return jsonify({"status": "success"})
    except:
        db.session.rollback(); return jsonify({"error": "Error"}), 500

@app.route('/delete_sale/<int:id>')
def delete_sale(id):
    sale = Sale.query.get(id)
    if sale:
        items = json.loads(sale.items_json)
        for item in items:
            p = Product.query.get(item['id'])
            if p: p.stock += item['qty']
        db.session.delete(sale); db.session.commit()
    return redirect(url_for('admin'))

def open_browser():
    webbrowser.open_new("http://127.0.0.1:5000")

if __name__ == '__main__':
    # Start timer to open browser 1.5 seconds after app launches
    Timer(1.5, open_browser).start()
    
    # Run the Flask server
    app.run(host="127.0.0.1", port=5000, debug=False)