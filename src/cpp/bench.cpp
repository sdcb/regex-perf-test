#include <chrono>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <regex>
#include <sstream>
#include <string>
#include <vector>

#ifdef HAVE_PCRE2
#define PCRE2_CODE_UNIT_WIDTH 8
#include <pcre2.h>
#endif

namespace {

constexpr const char* kPattern = R"(\"TSLA.*?\")";

struct Options {
    std::string case_name;
    std::string data_path;
    long long expected = -1;
    int iterations = 0;
    int warmup = 0;
};

[[noreturn]] void fail(const std::string& message, int code = 2) {
    std::cerr << message << "\n";
    std::exit(code);
}

std::string arg_value(int argc, char** argv, int& i) {
    if (i + 1 >= argc) {
        fail(std::string("missing value for ") + argv[i]);
    }
    return argv[++i];
}

Options parse_args(int argc, char** argv) {
    Options options;
    for (int i = 1; i < argc; ++i) {
        std::string arg = argv[i];
        if (arg == "--case") {
            options.case_name = arg_value(argc, argv, i);
        } else if (arg == "--data") {
            options.data_path = arg_value(argc, argv, i);
        } else if (arg == "--expected") {
            options.expected = std::stoll(arg_value(argc, argv, i));
        } else if (arg == "--iterations") {
            options.iterations = std::stoi(arg_value(argc, argv, i));
        } else if (arg == "--warmup") {
            options.warmup = std::stoi(arg_value(argc, argv, i));
        } else {
            fail("unknown argument: " + arg);
        }
    }
    if (options.case_name.empty() || options.data_path.empty() || options.expected < 0 ||
        options.iterations <= 0 || options.warmup < 0) {
        fail("usage: bench --case NAME --data PATH --expected N --iterations N --warmup N");
    }
    return options;
}

std::vector<std::string> read_lines(const std::string& path) {
    std::ifstream input(path);
    if (!input) {
        fail("failed to open data file: " + path, 1);
    }
    std::vector<std::string> lines;
    std::string line;
    while (std::getline(input, line)) {
        lines.push_back(line);
    }
    return lines;
}

long long match_std_regex(const std::vector<std::string>& lines, const std::regex& re) {
    long long matches = 0;
    for (const auto& line : lines) {
        if (std::regex_search(line, re)) {
            ++matches;
        }
    }
    return matches;
}

#ifdef HAVE_PCRE2
struct Pcre2Regex {
    pcre2_code* code = nullptr;
    pcre2_match_data* match_data = nullptr;
    bool jit = false;

    explicit Pcre2Regex(bool use_jit) : jit(use_jit) {
        int error_code = 0;
        PCRE2_SIZE error_offset = 0;
        code = pcre2_compile(reinterpret_cast<PCRE2_SPTR>(kPattern), PCRE2_ZERO_TERMINATED, 0,
                             &error_code, &error_offset, nullptr);
        if (code == nullptr) {
            fail("PCRE2 compile failed", 1);
        }
        if (jit) {
            int jit_rc = pcre2_jit_compile(code, PCRE2_JIT_COMPLETE);
            if (jit_rc < 0) {
                fail("PCRE2 JIT compile failed: " + std::to_string(jit_rc), 1);
            }
        }
        match_data = pcre2_match_data_create_from_pattern(code, nullptr);
        if (match_data == nullptr) {
            fail("PCRE2 match data allocation failed", 1);
        }
    }

    ~Pcre2Regex() {
        if (match_data != nullptr) {
            pcre2_match_data_free(match_data);
        }
        if (code != nullptr) {
            pcre2_code_free(code);
        }
    }
};

long long match_pcre2(const std::vector<std::string>& lines, Pcre2Regex& re) {
    long long matches = 0;
    for (const auto& line : lines) {
        int rc = re.jit ? pcre2_jit_match(re.code, reinterpret_cast<PCRE2_SPTR>(line.c_str()),
                                          line.size(), 0, 0, re.match_data, nullptr)
                        : pcre2_match(re.code, reinterpret_cast<PCRE2_SPTR>(line.c_str()),
                                      line.size(), 0, 0, re.match_data, nullptr);
        if (rc >= 0) {
            ++matches;
        }
    }
    return matches;
}
#endif

std::string compiler_version() {
#ifdef _MSC_VER
    return "MSVC " + std::to_string(_MSC_VER);
#elif defined(__GNUC__)
    return "GCC " + std::to_string(__GNUC__) + "." + std::to_string(__GNUC_MINOR__) + "." +
           std::to_string(__GNUC_PATCHLEVEL__);
#else
    return "unknown";
#endif
}

#ifdef HAVE_PCRE2
std::string pcre2_version() {
    char buffer[64] = {};
    int rc = pcre2_config(PCRE2_CONFIG_VERSION, buffer);
    if (rc < 0) {
        return "PCRE2 unknown";
    }
    return std::string("PCRE2 ") + buffer + " / " + compiler_version();
}
#endif

double elapsed_ms(std::chrono::steady_clock::time_point start,
                  std::chrono::steady_clock::time_point end) {
    return std::chrono::duration<double, std::milli>(end - start).count();
}

void append_json_string(std::ostream& out, const std::string& value) {
    out << '"';
    for (char ch : value) {
        if (ch == '\\' || ch == '"') {
            out << '\\';
        }
        out << ch;
    }
    out << '"';
}

}  // namespace

int main(int argc, char** argv) {
    Options options = parse_args(argc, argv);

    auto read_start = std::chrono::steady_clock::now();
    std::vector<std::string> lines = read_lines(options.data_path);
    auto read_end = std::chrono::steady_clock::now();

    std::regex std_re(kPattern, std::regex::ECMAScript);
#ifdef HAVE_PCRE2
    const bool needs_pcre2 = options.case_name == "pcre2" || options.case_name == "pcre2-jit";
    Pcre2Regex pcre2_re(options.case_name == "pcre2-jit");
#endif

    auto run_once = [&]() -> long long {
        if (options.case_name == "msvc-std" || options.case_name == "mingw-std") {
            return match_std_regex(lines, std_re);
        }
#ifdef HAVE_PCRE2
        if (options.case_name == "pcre2") {
            return match_pcre2(lines, pcre2_re);
        }
        if (options.case_name == "pcre2-jit") {
            return match_pcre2(lines, pcre2_re);
        }
#endif
        fail("unsupported case for this executable: " + options.case_name);
    };

    for (int i = 0; i < options.warmup; ++i) {
        long long matches = run_once();
        if (matches != options.expected) {
            fail("warmup match mismatch: " + std::to_string(matches) + " != " +
                     std::to_string(options.expected),
                 1);
        }
    }

    std::vector<double> iteration_ms;
    long long last_matches = 0;
    for (int i = 0; i < options.iterations; ++i) {
        auto start = std::chrono::steady_clock::now();
        last_matches = run_once();
        auto end = std::chrono::steady_clock::now();
        if (last_matches != options.expected) {
            fail("match mismatch: " + std::to_string(last_matches) + " != " +
                     std::to_string(options.expected),
                 1);
        }
        iteration_ms.push_back(elapsed_ms(start, end));
    }

    double total_ms = 0.0;
    for (double value : iteration_ms) {
        total_ms += value;
    }

    std::cout << "{\"case\":";
    append_json_string(std::cout, options.case_name);
    std::cout << ",\"engine\":";
    append_json_string(std::cout,
                       options.case_name == "mingw-std" ? "C++ std::regex (libstdc++)"
                                                         : options.case_name == "msvc-std"
                                                               ? "C++ std::regex (MSVC STL)"
                                                               : options.case_name == "pcre2"
                                                                     ? "PCRE2"
                                                                     : "PCRE2 JIT");
    std::cout << ",\"version\":";
#ifdef HAVE_PCRE2
    append_json_string(std::cout, needs_pcre2 ? pcre2_version() : compiler_version());
#else
    append_json_string(std::cout, compiler_version());
#endif
    std::cout << ",\"lines\":" << lines.size();
    std::cout << ",\"read_ms\":" << elapsed_ms(read_start, read_end);
    std::cout << ",\"iteration_ms\":[";
    for (std::size_t i = 0; i < iteration_ms.size(); ++i) {
        if (i != 0) {
            std::cout << ',';
        }
        std::cout << iteration_ms[i];
    }
    std::cout << "],\"avg_ms\":" << (total_ms / iteration_ms.size());
    std::cout << ",\"matches\":" << last_matches << "}\n";

    return 0;
}
