#include "eel_vm.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <ctype.h>

#define EEL_MAX_VARS 8192
#define EEL_MAX_NAME 96
#define EEL_MEG_SIZE 65536
#define EEL_CLOSEFACT 0.00001

static double g_gmegabuf[EEL_MEG_SIZE];
static char g_varnames[EEL_MAX_VARS][EEL_MAX_NAME];
static int g_nvarnames = 0;

static int global_var_slot(const char* name, int create) {
    char low[EEL_MAX_NAME];
    size_t k = 0;
    for (size_t i = 0; name[i] && k < EEL_MAX_NAME - 1; i++) {
        low[k++] = (char)tolower((unsigned char)name[i]);
    }
    low[k] = 0;
    for (int i = 0; i < g_nvarnames; i++) {
        if (strcmp(g_varnames[i], low) == 0) return i;
    }
    if (!create || g_nvarnames >= EEL_MAX_VARS) return -1;
    int ix = g_nvarnames++;
    memcpy(g_varnames[ix], low, k + 1);
    return ix;
}

double eel_global_mem_read(uint64_t idx) { return idx < EEL_MEG_SIZE ? g_gmegabuf[idx] : 0.0; }
void eel_global_mem_write(uint64_t idx, double val) { if (idx < EEL_MEG_SIZE) g_gmegabuf[idx] = val; }
double eel_pow(double a, double b) { return pow(a, b); }

static double eel_sigmoid(double x, double c) {
    double t = 1.0 + exp(-x * c);
    return fabs(t) > EEL_CLOSEFACT ? 1.0 / t : 0.0;
}

static double eel_rand_scaled(double x) {
    double n = floor(x);
    if (n < 1.0) n = 1.0;
    double u = (double)arc4random() * (1.0 / (double)0xFFFFFFFFu);
    return u * n;
}

struct EelVM {
    double vars[EEL_MAX_VARS];
    double megabuf[EEL_MEG_SIZE];
    int rand_state;
};

EelVM* eel_vm_create(void) {
    EelVM* vm = (EelVM*)calloc(1, sizeof(EelVM));
    vm->rand_state = 1234567;
    return vm;
}
void eel_vm_destroy(EelVM* vm) { free(vm); }

void eel_vm_set_var(EelVM* vm, const char* name, double val) {
    if (!vm || !name) return;
    int slot = global_var_slot(name, 1);
    if (slot >= 0) vm->vars[slot] = val;
}

double eel_vm_get_var(EelVM* vm, const char* name) {
    if (!vm || !name) return 0.0;
    int slot = global_var_slot(name, 0);
    return slot >= 0 ? vm->vars[slot] : 0.0;
}

/* ---------------- Lexer ---------------- */

enum TokType { T_END = 0, T_NUM, T_ID, T_OP, T_LP, T_RP, T_COMMA, T_SEMI, T_QUEST, T_COLON, T_STR };
typedef struct Token { int type; double num; char text[64]; } Token;
typedef struct Lexer { const char* s; size_t pos; Token cur; } Lexer;

static void lex_next(Lexer* L) {
    const char* s = L->s;
    size_t p = L->pos;
    while (s[p] && isspace((unsigned char)s[p])) p++;
    Token t; memset(&t, 0, sizeof(t));
    char c = s[p];
    if (!c) { t.type = T_END; L->pos = p; L->cur = t; return; }
    if (c == '"' || c == '\'') {
        char q = c; p++;
        while (s[p] && s[p] != q) p++;
        if (s[p]) p++;
        t.type = T_STR; t.num = 0.0; L->pos = p; L->cur = t; return;
    }
    if (isdigit((unsigned char)c) || (c == '.' && isdigit((unsigned char)s[p + 1]))) {
        char* endp = NULL;
        t.num = strtod(s + p, &endp);
        t.type = T_NUM; L->pos = (size_t)(endp - s); L->cur = t; return;
    }
    if (isalpha((unsigned char)c) || c == '_') {
        size_t k = 0;
        while (s[p] && (isalnum((unsigned char)s[p]) || s[p] == '_')) {
            if (k < sizeof(t.text) - 1) t.text[k++] = (char)tolower((unsigned char)s[p]);
            p++;
        }
        t.text[k] = 0; t.type = T_ID; L->pos = p; L->cur = t; return;
    }
    char c2 = s[p + 1];
    t.type = T_OP; t.text[0] = c; t.text[1] = 0;
    if ((c == '=' && c2 == '=') || (c == '!' && c2 == '=') ||
        (c == '<' && c2 == '=') || (c == '>' && c2 == '=') ||
        (c == '&' && c2 == '&') || (c == '|' && c2 == '|') ||
        (c == '+' && c2 == '=') || (c == '-' && c2 == '=') ||
        (c == '*' && c2 == '=') || (c == '/' && c2 == '=') ||
        (c == '%' && c2 == '=') || (c == '^' && c2 == '=')) {
        t.text[0] = c; t.text[1] = c2; t.text[2] = 0;
        L->pos = p + 2; L->cur = t; return;
    }
    L->pos = p + 1;
    if (c == '(') t.type = T_LP;
    else if (c == ')') t.type = T_RP;
    else if (c == ',') t.type = T_COMMA;
    else if (c == ';') t.type = T_SEMI;
    else if (c == '?') t.type = T_QUEST;
    else if (c == ':') t.type = T_COLON;
    L->cur = t;
}

/* ---------------- AST ---------------- */

enum NodeKind { N_NUM = 1, N_VAR, N_CALL, N_MEG, N_GMEG, N_ASSIGN, N_SEQ, N_TERNARY, N_UNARY, N_BIN, N_LOOP, N_WHILE };

enum FuncCode {
    F_IF = 1, F_ABOVE, F_BELOW, F_EQUAL, F_BNOT, F_BAND, F_BOR, F_SIGMOID,
    F_SQR, F_SIGN, F_INT, F_RAND, F_POW, F_MIN, F_MAX,
    F_SIN, F_COS, F_TAN, F_ASIN, F_ACOS, F_ATAN, F_ATAN2, F_SQRT, F_ABS, F_EXP, F_LOG, F_LOG10,
    F_FLOOR, F_CEIL, F_SINH, F_COSH, F_TANH, F_MEMCPY
};

enum Op { O_ADD = 1, O_SUB, O_MUL, O_DIV, O_MOD, O_POW, O_EQ, O_NE, O_LT, O_GT, O_LE, O_GE, O_AND, O_OR, O_NEG, O_NOT };

typedef struct Node {
    int kind;
    int op;
    int compound; // for N_ASSIGN: 0 plain assign, else Op to apply with old value
    double num;
    struct Node* a;
    struct Node* b;
    struct Node* c;
    struct Node** args;
    int nargs;
} Node;

struct EelProgram {
    Node** nodes;
    int count;
    int cap;
    Node* root;
    char err[256];
};

static Node* alloc_node(EelProgram* P) {
    if (P->count >= P->cap) {
        P->cap = P->cap ? P->cap * 2 : 4096;
        P->nodes = (Node**)realloc(P->nodes, (size_t)P->cap * sizeof(Node*));
    }
    Node* n = (Node*)calloc(1, sizeof(Node));
    P->nodes[P->count++] = n;
    return n;
}

static int lookup_func(const char* n) {
    static const struct { const char* name; int code; } tbl[] = {
        {"if", F_IF}, {"above", F_ABOVE}, {"below", F_BELOW}, {"equal", F_EQUAL},
        {"bnot", F_BNOT}, {"band", F_BAND}, {"bor", F_BOR}, {"sigmoid", F_SIGMOID},
        {"sqr", F_SQR}, {"sign", F_SIGN}, {"int", F_INT}, {"rand", F_RAND}, {"pow", F_POW},
        {"min", F_MIN}, {"max", F_MAX}, {"sin", F_SIN}, {"cos", F_COS}, {"tan", F_TAN},
        {"asin", F_ASIN}, {"acos", F_ACOS}, {"atan", F_ATAN}, {"atan2", F_ATAN2},
        {"sqrt", F_SQRT}, {"abs", F_ABS}, {"exp", F_EXP}, {"log", F_LOG}, {"log10", F_LOG10},
        {"floor", F_FLOOR}, {"ceil", F_CEIL}, {"sinh", F_SINH}, {"cosh", F_COSH}, {"tanh", F_TANH},
        {"memcpy", F_MEMCPY}, {NULL, 0}
    };
    for (int i = 0; tbl[i].name; i++) if (!strcmp(n, tbl[i].name)) return tbl[i].code;
    return -1;
}

static int binary_op_code(const char* s, int* prec, int* rassoc, int* compound) {
    *rassoc = 0; *compound = 0;
    if (!strcmp(s, "=")) { *prec = 3; *rassoc = 1; return 0; }
    if (!strcmp(s, "+=")) { *prec = 3; *rassoc = 1; *compound = O_ADD; return 0; }
    if (!strcmp(s, "-=")) { *prec = 3; *rassoc = 1; *compound = O_SUB; return 0; }
    if (!strcmp(s, "*=")) { *prec = 3; *rassoc = 1; *compound = O_MUL; return 0; }
    if (!strcmp(s, "/=")) { *prec = 3; *rassoc = 1; *compound = O_DIV; return 0; }
    if (!strcmp(s, "%=")) { *prec = 3; *rassoc = 1; *compound = O_MOD; return 0; }
    if (!strcmp(s, "^=")) { *prec = 3; *rassoc = 1; *compound = O_POW; return 0; }
    if (!strcmp(s, "+")) { *prec = 15; return O_ADD; }
    if (!strcmp(s, "-")) { *prec = 15; return O_SUB; }
    if (!strcmp(s, "*")) { *prec = 17; return O_MUL; }
    if (!strcmp(s, "/")) { *prec = 17; return O_DIV; }
    if (!strcmp(s, "%")) { *prec = 17; return O_MOD; }
    if (!strcmp(s, "^")) { *prec = 21; *rassoc = 1; return O_POW; }
    if (!strcmp(s, "==")) { *prec = 11; return O_EQ; }
    if (!strcmp(s, "!=")) { *prec = 11; return O_NE; }
    if (!strcmp(s, "<")) { *prec = 13; return O_LT; }
    if (!strcmp(s, ">")) { *prec = 13; return O_GT; }
    if (!strcmp(s, "<=")) { *prec = 13; return O_LE; }
    if (!strcmp(s, ">=")) { *prec = 13; return O_GE; }
    if (!strcmp(s, "&") || !strcmp(s, "&&")) { *prec = 9; return O_AND; }
    if (!strcmp(s, "|") || !strcmp(s, "||")) { *prec = 7; return O_OR; }
    return -1;
}

typedef struct Parser { Lexer lex; EelProgram* P; char err[256]; int failed; } Parser;

static void perr(Parser* P, const char* m) {
    if (!P->failed) {
        P->failed = 1;
        snprintf(P->err, sizeof(P->err), "%s (token '%s')", m, P->lex.cur.text);
    }
}

static Node* parse_expr(Parser* P, int min_bp);

static Node* parse_primary(Parser* P) {
    Token t = P->lex.cur;
    if (t.type == T_NUM || t.type == T_STR) {
        lex_next(&P->lex);
        Node* n = alloc_node(P->P); n->kind = N_NUM; n->num = t.num;
        return n;
    }
    if (t.type == T_SEMI || t.type == T_RP || t.type == T_END || t.type == T_COMMA) {
        Node* n = alloc_node(P->P); n->kind = N_NUM; n->num = 0.0;
        if (t.type == T_SEMI) lex_next(&P->lex);
        return n;
    }
    if (t.type == T_OP && (!strcmp(t.text, "-") || !strcmp(t.text, "+") || !strcmp(t.text, "!"))) {
        lex_next(&P->lex);
        Node* rhs = parse_expr(P, 19);
        if (!strcmp(t.text, "+")) return rhs;
        Node* n = alloc_node(P->P);
        n->kind = N_UNARY; n->op = (!strcmp(t.text, "-")) ? O_NEG : O_NOT; n->a = rhs;
        return n;
    }
    if (t.type == T_LP) {
        lex_next(&P->lex);
        Node* inner = parse_expr(P, 0);
        if (P->lex.cur.type == T_RP) lex_next(&P->lex);
        else perr(P, "expected ')'");
        return inner;
    }
    if (t.type == T_ID) {
        char name[64]; strcpy(name, t.text);
        lex_next(&P->lex);
        if (P->lex.cur.type != T_LP) {
            Node* n = alloc_node(P->P); n->kind = N_VAR; n->op = global_var_slot(name, 1);
            if (n->op < 0) perr(P, "too many variables");
            return n;
        }
        lex_next(&P->lex);
        Node** args = NULL;
        int nargs = 0, cap = 0;
        while (P->lex.cur.type != T_RP && P->lex.cur.type != T_END && !P->failed) {
            if (nargs == cap) { cap = cap ? cap * 2 : 8; args = (Node**)realloc(args, (size_t)cap * sizeof(Node*)); }
            args[nargs++] = parse_expr(P, 0);
            if (P->lex.cur.type == T_COMMA) lex_next(&P->lex);
            else break;
        }
        if (P->lex.cur.type == T_RP) lex_next(&P->lex);
        else perr(P, "expected ')' in call");
        Node* n = alloc_node(P->P);
        if (!strcmp(name, "loop")) { n->kind = N_LOOP; }
        else if (!strcmp(name, "while")) { n->kind = N_WHILE; }
        else if (!strcmp(name, "megabuf")) { n->kind = N_MEG; }
        else if (!strcmp(name, "gmegabuf")) { n->kind = N_GMEG; }
        else {
            int fc = lookup_func(name);
            if (fc < 0) { perr(P, "unknown function"); fc = F_SIN; }
            n->kind = N_CALL; n->op = fc;
        }
        n->nargs = nargs;
        n->args = (Node**)calloc((size_t)(nargs ? nargs : 1), sizeof(Node*));
        for (int i = 0; i < nargs; i++) n->args[i] = args[i];
        free(args);
        return n;
    }
    perr(P, "unexpected token");
    Node* n = alloc_node(P->P); n->kind = N_NUM;
    return n;
}

static Node* parse_expr(Parser* P, int min_bp) {
    Node* lhs = parse_primary(P);
    while (!P->failed) {
        Token t = P->lex.cur;
        if (t.type == T_SEMI) {
            if (1 < min_bp) break;
            lex_next(&P->lex);
            Node* rhs;
            if (P->lex.cur.type == T_END || P->lex.cur.type == T_RP || P->lex.cur.type == T_COMMA) {
                rhs = alloc_node(P->P); rhs->kind = N_NUM; rhs->num = 0.0;
            } else {
                rhs = parse_expr(P, 2);
            }
            Node* s = alloc_node(P->P); s->kind = N_SEQ; s->a = lhs; s->b = rhs; lhs = s;
            continue;
        }
        if (t.type == T_QUEST) {
            if (5 < min_bp) break;
            lex_next(&P->lex);
            Node* tr = parse_expr(P, 0);
            if (P->lex.cur.type == T_COLON) lex_next(&P->lex);
            else perr(P, "expected ':'");
            Node* fl = parse_expr(P, 5);
            Node* n = alloc_node(P->P); n->kind = N_TERNARY; n->a = lhs; n->b = tr; n->c = fl;
            lhs = n;
            continue;
        }
        if (t.type != T_OP) break;
        int prec = 0, rassoc = 0, comp = 0;
        int op = binary_op_code(t.text, &prec, &rassoc, &comp);
        if (op < 0 || prec < min_bp) break;
        lex_next(&P->lex);
        int rbp = rassoc ? prec : prec + 1;
        Node* rhs = parse_expr(P, rbp);
        if (op == 0) {
            Node* n = alloc_node(P->P); n->kind = N_ASSIGN; n->compound = comp; n->a = lhs; n->b = rhs;
            lhs = n;
        } else {
            Node* n = alloc_node(P->P); n->kind = N_BIN; n->op = op; n->a = lhs; n->b = rhs;
            lhs = n;
        }
    }
    return lhs;
}

EelProgram* eel_program_compile(const char* code, char* errbuf, int errcap) {
    if (errbuf && errcap > 0) errbuf[0] = 0;
    EelProgram* P = (EelProgram*)calloc(1, sizeof(EelProgram));
    Parser pr; memset(&pr, 0, sizeof(pr));
    pr.lex.s = code ? code : "";
    pr.P = P;
    lex_next(&pr.lex);
    P->root = parse_expr(&pr, 0);
    if (pr.failed || pr.lex.cur.type != T_END) {
        if (!pr.failed) snprintf(pr.err, sizeof(pr.err), "trailing token '%s'", pr.lex.cur.text);
        if (errbuf && errcap > 0) snprintf(errbuf, (size_t)errcap, "%s", pr.err);
        for (int i = 0; i < P->count; i++) { free(P->nodes[i]->args); free(P->nodes[i]); }
        free(P->nodes);
        free(P);
        return NULL;
    }
    return P;
}

void eel_program_free(EelProgram* P) {
    if (!P) return;
    for (int i = 0; i < P->count; i++) { free(P->nodes[i]->args); free(P->nodes[i]); }
    free(P->nodes);
    free(P);
}

/* ---------------- Evaluator ---------------- */

static double eval_node(EelVM* vm, const Node* n, int depth) {
    if (!n) return 0.0;
    if (depth > 512) return 0.0;
    switch (n->kind) {
        case N_NUM: return n->num;
        case N_VAR: return (n->op >= 0 && n->op < EEL_MAX_VARS) ? vm->vars[n->op] : 0.0;
        case N_SEQ: (void)eval_node(vm, n->a, depth + 1); return eval_node(vm, n->b, depth + 1);
        case N_TERNARY: {
            double c = eval_node(vm, n->a, depth + 1);
            return fabs(c) > EEL_CLOSEFACT ? eval_node(vm, n->b, depth + 1) : eval_node(vm, n->c, depth + 1);
        }
        case N_UNARY: {
            double v = eval_node(vm, n->a, depth + 1);
            if (n->op == O_NEG) return -v;
            return fabs(v) <= EEL_CLOSEFACT ? 1.0 : 0.0;
        }
        case N_MEG: case N_GMEG: {
            double idx = n->nargs > 0 ? eval_node(vm, n->args[0], depth + 1) : 0.0;
            int64_t i = (int64_t)idx;
            if (i < 0 || i >= EEL_MEG_SIZE) return 0.0;
            return (n->kind == N_MEG) ? vm->megabuf[i] : g_gmegabuf[i];
        }
        case N_ASSIGN: {
            double rhs = eval_node(vm, n->b, depth + 1);
            const Node* lhs = n->a;
            if (lhs->kind == N_VAR && lhs->op >= 0 && lhs->op < EEL_MAX_VARS) {
                double cur = vm->vars[lhs->op];
                double nv = rhs;
                switch (n->compound) {
                    case O_ADD: nv = cur + rhs; break;
                    case O_SUB: nv = cur - rhs; break;
                    case O_MUL: nv = cur * rhs; break;
                    case O_DIV: nv = fabs(rhs) > 1e-15 ? cur / rhs : 0.0; break;
                    case O_MOD: nv = fabs(rhs) > 1e-15 ? fmod(cur, rhs) : 0.0; break;
                    case O_POW: nv = pow(cur, rhs); break;
                    default: nv = rhs; break;
                }
                vm->vars[lhs->op] = nv;
                return nv;
            }
            if (lhs->kind == N_MEG || lhs->kind == N_GMEG) {
                double idx = lhs->nargs > 0 ? eval_node(vm, lhs->args[0], depth + 1) : 0.0;
                int64_t i = (int64_t)idx;
                if (i >= 0 && i < EEL_MEG_SIZE) {
                    double cur = (lhs->kind == N_MEG) ? vm->megabuf[i] : g_gmegabuf[i];
                    double nv = rhs;
                    switch (n->compound) {
                        case O_ADD: nv = cur + rhs; break;
                        case O_SUB: nv = cur - rhs; break;
                        case O_MUL: nv = cur * rhs; break;
                        case O_DIV: nv = fabs(rhs) > 1e-15 ? cur / rhs : 0.0; break;
                        default: break;
                    }
                    if (lhs->kind == N_MEG) vm->megabuf[i] = nv; else g_gmegabuf[i] = nv;
                }
                return rhs;
            }
            return rhs;
        }
        case N_LOOP: {
            double cnt = n->nargs > 0 ? eval_node(vm, n->args[0], depth + 1) : 0.0;
            int64_t lim = (int64_t)floor(cnt);
            if (lim < 0) lim = 0;
            if (lim > 1000000) lim = 1000000;
            double last = 0.0;
            for (int64_t i = 0; i < lim; i++) {
                for (int a = 1; a < n->nargs; a++) last = eval_node(vm, n->args[a], depth + 1);
            }
            return last;
        }
        case N_WHILE: {
            double last = 0.0;
            for (int iter = 0; iter < 1000000; iter++) {
                double c = n->nargs > 0 ? eval_node(vm, n->args[0], depth + 1) : 0.0;
                if (fabs(c) <= EEL_CLOSEFACT) break;
                for (int a = 1; a < n->nargs; a++) last = eval_node(vm, n->args[a], depth + 1);
            }
            return last;
        }
        case N_BIN: {
            double a = eval_node(vm, n->a, depth + 1);
            double b = eval_node(vm, n->b, depth + 1);
            switch (n->op) {
                case O_ADD: return a + b;
                case O_SUB: return a - b;
                case O_MUL: return a * b;
                case O_DIV: return fabs(b) > 1e-15 ? a / b : 0.0;
                case O_MOD: return fabs(b) > 1e-15 ? fmod(a, b) : 0.0;
                case O_POW: return eel_pow(a, b);
                case O_EQ: return fabs(a - b) <= EEL_CLOSEFACT ? 1.0 : 0.0;
                case O_NE: return fabs(a - b) > EEL_CLOSEFACT ? 1.0 : 0.0;
                case O_LT: return a < b - EEL_CLOSEFACT ? 1.0 : 0.0;
                case O_GT: return a > b + EEL_CLOSEFACT ? 1.0 : 0.0;
                case O_LE: return !(a > b + EEL_CLOSEFACT) ? 1.0 : 0.0;
                case O_GE: return !(a < b - EEL_CLOSEFACT) ? 1.0 : 0.0;
                case O_AND: return (fabs(a) > EEL_CLOSEFACT && fabs(b) > EEL_CLOSEFACT) ? 1.0 : 0.0;
                case O_OR: return (fabs(a) > EEL_CLOSEFACT || fabs(b) > EEL_CLOSEFACT) ? 1.0 : 0.0;
            }
            return 0.0;
        }
        case N_CALL: {
            int fc = n->op;
            if (fc == F_IF) {
                double c = n->nargs > 0 ? eval_node(vm, n->args[0], depth + 1) : 0.0;
                if (fabs(c) > EEL_CLOSEFACT) return n->nargs > 1 ? eval_node(vm, n->args[1], depth + 1) : 0.0;
                return n->nargs > 2 ? eval_node(vm, n->args[2], depth + 1) : 0.0;
            }
            double a[8] = {0,0,0,0,0,0,0,0};
            for (int i = 0; i < n->nargs && i < 8; i++) a[i] = eval_node(vm, n->args[i], depth + 1);
            switch (fc) {
                case F_ABOVE: return a[0] > a[1] + EEL_CLOSEFACT ? 1.0 : 0.0;
                case F_BELOW: return a[0] < a[1] - EEL_CLOSEFACT ? 1.0 : 0.0;
                case F_EQUAL: return fabs(a[0] - a[1]) <= EEL_CLOSEFACT ? 1.0 : 0.0;
                case F_BNOT: return fabs(a[0]) <= EEL_CLOSEFACT ? 1.0 : 0.0;
                case F_BAND: return (fabs(a[0]) > EEL_CLOSEFACT && fabs(a[1]) > EEL_CLOSEFACT) ? 1.0 : 0.0;
                case F_BOR: return (fabs(a[0]) > EEL_CLOSEFACT || fabs(a[1]) > EEL_CLOSEFACT) ? 1.0 : 0.0;
                case F_SIGMOID: return eel_sigmoid(a[0], a[1]);
                case F_SQR: return a[0] * a[0];
                case F_SIGN: return a[0] > EEL_CLOSEFACT ? 1.0 : (a[0] < -EEL_CLOSEFACT ? -1.0 : 0.0);
                case F_INT: return (double)(int64_t)a[0];
                case F_RAND: return eel_rand_scaled(a[0]);
                case F_POW: return eel_pow(a[0], a[1]);
                case F_MIN: return a[0] < a[1] ? a[0] : a[1];
                case F_MAX: return a[0] > a[1] ? a[0] : a[1];
                case F_SIN: return sin(a[0]);
                case F_COS: return cos(a[0]);
                case F_TAN: return tan(a[0]);
                case F_ASIN: return asin(a[0]);
                case F_ACOS: return acos(a[0]);
                case F_ATAN: return atan(a[0]);
                case F_ATAN2: return atan2(a[0], a[1]);
                case F_SQRT: return a[0] >= 0 ? sqrt(a[0]) : 0.0;
                case F_ABS: return fabs(a[0]);
                case F_EXP: return exp(a[0]);
                case F_LOG: return log(a[0]);
                case F_LOG10: return log10(a[0]);
                case F_FLOOR: return floor(a[0]);
                case F_CEIL: return ceil(a[0]);
                case F_SINH: return sinh(a[0]);
                case F_COSH: return cosh(a[0]);
                case F_TANH: return tanh(a[0]);
                case F_MEMCPY: return 0.0;
                default: return 0.0;
            }
        }
        default: return 0.0;
    }
}

double eel_program_run(EelVM* vm, const EelProgram* prog) {
    if (!vm || !prog || !prog->root) return 0.0;
    return eval_node(vm, prog->root, 0);
}
