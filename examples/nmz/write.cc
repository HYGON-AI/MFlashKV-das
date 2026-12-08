#include "common.hpp"

using namespace mflashkv;

int main(int argc, char** argv) {
    if (argc != 6) {
        std::fprintf(stderr, "Usage: write RUN_DIRECTORY GPU HCA GID_INDEX BLOCK_ID\n");
        return 2;
    }
    example::Session session;
    int exit_code = 0;
    try {
        session.open(argv);
        uint8_t block[kBlockBytes];
        for (size_t i = 0; i < sizeof(block); ++i)
            block[i] = static_cast<uint8_t>(i * 31 + 7);
        example::check(hipMemcpy(session.page, block, sizeof(block), hipMemcpyHostToDevice));
        session.run_graph([](const IoBatch* batch, hipStream_t stream) {
            const int rc = mflashkv::nmz::submit_batches(batch, 1, stream, Operation::Write);
            return rc ? rc : mflashkv::nmz::finish_batches(batch, 1, stream);
        });
        example::save(std::string(argv[1]) + "/wrote.bin", block, sizeof(block));
    } catch (const std::exception& e) {
        std::fprintf(stderr, "%s\n", e.what());
        exit_code = 1;
    }
    return session.close(exit_code);
}
